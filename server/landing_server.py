#!/usr/bin/env python3
"""Server della rete sul PC (pipeline P, prototipo P1): riceve i frame dal telefono, esegue la rete e
rimanda le rilevazioni. Zona, logica del fallo, punteggio e allarme restano sul telefono.

Uso (dalla cartella "tchoukball landing project", con il venv attivo):
    unset PYTHONPATH
    source .venv/bin/activate
    python landing_detector/server/landing_server.py --model models/landing_s_1280_v8.pt

Il telefono si collega con l'app compilata con l'indirizzo del PC (vedi kPcAddress in
lib/config/constants.dart):
    Wi-Fi / hotspot:  flutter run --dart-define=PC_ADDRESS=<IP del PC>:5005
                      (IP del PC: `hostname -I`; la porta 5005 deve essere aperta nel firewall)
    cavo USB:         adb reverse tcp:5005 tcp:5005
                      flutter run --dart-define=PC_ADDRESS=127.0.0.1:5005

Protocollo (interi big-endian; dettagli anche in RemotePredictor.kt, lato telefono):
  telefono → PC, un messaggio per frame:
    "LDF1" | u32 lunghezza intestazione | u32 lunghezza JPEG | intestazione JSON | JPEG
    intestazione: {"id", "t" (istante di cattura, ns), "rot" (gradi in senso orario per
                   raddrizzare il JPEG), "masks" (classi di cui servono le maschere, "*" = tutte),
                   "act" (true in azione, false a riposo)}
  PC → telefono, una risposta per ogni frame, nello stesso ordine:
    "LDR1" | u32 lunghezza intestazione | u32 lunghezza maschere | intestazione JSON | maschere
    intestazione: {"id", "skipped", "w", "h" (griglia delle maschere), "ms": {"dec", "net", "post"},
                   "det": [[classe, conf, x1, y1, x2, y2 (normalizzati sul frame dritto), n. maschera o -1]],
                   "clk": {"rx0", "rx1" (primo e ultimo byte del frame ricevuti), "tx" (risposta inviata),
                           in ns dell'orologio del PC: il telefono ne ricava andata, PC e ritorno}}
    maschere: una dopo l'altra, w*h bit riga per riga (numpy.packbits), ognuna arrotondata al byte.

Il telefono tiene al massimo 2 frame in viaggio e ne manda un altro solo quando arriva una
risposta, quindi qui non si forma una coda. Se comunque arrivasse un frame mentre un altro aspetta
ancora la rete, vince l'ultimo e quello vecchio riceve una risposta "skipped" (il telefono aspetta
una risposta per ogni frame).

Stessa rete, soglie e griglia di tool/replay_video.py: confidenza 0.25, IoU 0.5, al massimo 30
rilevamenti; maschere a 1/4 della risoluzione della rete, senza il bordo del letterbox (frame
1280x960 con la s a 1280 → griglia 320x240). Un riepilogo ogni 10 s sul terminale.

Ricerca automatica (pipeline P, passo 6): ogni secondo il server manda in broadcast UDP, sulla porta 5006
di ogni rete a cui è collegato il PC, un annuncio
    "LDA1" | JSON {"v": 1, "name" (nome del PC), "port" (porta TCP), "model", "prec" ("FP16"/"FP32"),
                   "busy" (true se un telefono è già collegato)}
Il telefono ascolta sulla 5006 e prende l'indirizzo dal mittente del pacchetto. Nessun dato della
partita viaggia nell'annuncio; --no-announce lo spegne (resta l'indirizzo a mano).

La rete gira in FP16 (calcoli a 16 bit); con --fp32 si torna a 32 bit.

Intoppi del Wi-Fi (pipeline P, punto 1 bis): sempre, anche senza --verbose, una riga "PAUSA" quando
in azione passano più di 300 ms senza dati tra un frame e il successivo, o quando un frame impiega più
di 300 ms ad arrivare tutto. Ora con i millesimi, da confrontare con le righe "LENTO" del telefono
(logcat, tag LandingRemote).
"""

import argparse
import ipaddress
import json
import socket
import struct
import subprocess
import sys
import threading
import time
from datetime import datetime
from pathlib import Path

import cv2
import numpy as np
import torch
from ultralytics import YOLO

PROJECT = Path(__file__).resolve().parents[1]  # cartella landing_detector
sys.path.insert(0, str(PROJECT / "tool"))
from replay_video import CONF, IOU, MAX_DET, content_rect, model_imgsz, parse_imgsz  # noqa: E402

MAGIC_FRAME = b"LDF1"
MAGIC_RESULT = b"LDR1"
MAGIC_ANNOUNCE = b"LDA1"
ANNOUNCE_PERIOD_S = 1.0
SUMMARY_PERIOD_S = 10.0
STALL_NS = 300_000_000  # pausa nell'arrivo dei frame da segnalare (in azione)
ROTATIONS = {90: cv2.ROTATE_90_CLOCKWISE, 180: cv2.ROTATE_180, 270: cv2.ROTATE_90_COUNTERCLOCKWISE}


def recv_exact(conn: socket.socket, n: int) -> bytes:
    """Legge esattamente n byte (recv può restituirne meno). Connessione chiusa → ConnectionError."""
    buf = bytearray()
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("il telefono ha chiuso la connessione")
        buf += chunk
    return bytes(buf)


def send_answer(conn: socket.socket, lock: threading.Lock, header: dict, masks: bytes = b""):
    head = json.dumps(header, separators=(",", ":")).encode()
    with lock:  # due thread possono rispondere (lettore: "skipped"; rete: risultati)
        conn.sendall(MAGIC_RESULT + struct.pack(">II", len(head), len(masks)) + head + masks)


def clock() -> str:
    """Ora con i millesimi, per confrontare le righe del server con quelle del telefono."""
    return datetime.now().strftime("%H:%M:%S.%f")[:-3]


class Stats:
    """Medie ogni 10 s: frame/s, dimensione dei JPEG, banda, tempi di decodifica, rete e post, pause."""

    def __init__(self):
        self.reset()

    def reset(self):
        self.start = time.time()
        self.frames = self.skipped = self.bytes = self.stalls = 0
        self.dec = self.net = self.post = 0.0

    def maybe_print(self):
        s = time.time() - self.start
        if s < SUMMARY_PERIOD_S:
            return
        n = max(self.frames, 1)
        print(f"{time.strftime('%H:%M:%S')} | {self.frames / s:.1f} frame/s ({self.skipped} saltati, "
              f"{self.stalls} pause) | "
              f"JPEG {self.bytes / 1024 / max(self.frames + self.skipped, 1):.0f} KB, "
              f"{self.bytes * 8 / 1e6 / s:.1f} Mbit/s | decodifica {self.dec / n:.1f} ms | "
              f"rete {self.net / n:.1f} ms | post {self.post / n:.1f} ms", flush=True)
        self.reset()


def analyze(model, args, jpeg: bytes, head: dict) -> tuple[dict, bytes]:
    """JPEG → (intestazione della risposta, maschere impacchettate)."""
    t0 = time.perf_counter()
    img = cv2.imdecode(np.frombuffer(jpeg, np.uint8), cv2.IMREAD_COLOR)  # BGR, come cv2 nel replay
    if img is None:
        raise ValueError("JPEG non valido")
    rot = int(head.get("rot", 0)) % 360
    if rot in ROTATIONS:
        img = cv2.rotate(img, ROTATIONS[rot])
    t1 = time.perf_counter()
    r = model.predict(img, imgsz=args.imgsz, conf=CONF, iou=IOU, max_det=MAX_DET, device=args.device,
                      quantize=args.quantize, verbose=False)[0]
    t2 = time.perf_counter()

    wanted = set(head.get("masks", ["*"]))
    h0, w0 = img.shape[:2]
    masks = None if r.masks is None else r.masks.data.cpu().numpy()  # (n, altezza, larghezza)
    gw = gh = 0
    det, packed = [], []
    if masks is not None:
        top, left, nh, nw = content_rect(h0, w0, *masks.shape[1:])
    for k in range(len(r.boxes)):
        cls = r.names[int(r.boxes.cls[k])]
        x1, y1, x2, y2 = (round(float(v), 4) for v in r.boxes.xyxyn[k])
        index = -1
        if masks is not None and ("*" in wanted or cls in wanted):
            # Senza il bordo del letterbox, centro di ogni blocco 4x4: come il plugin e il replay.
            cell = masks[k, top:top + nh, left:left + nw][2::4, 2::4] > 0
            gh, gw = cell.shape
            index = len(packed)
            packed.append(np.packbits(cell.reshape(-1)).tobytes())  # 8 celle per byte, MSB per primo
        det.append([cls, round(float(r.boxes.conf[k]), 3), x1, y1, x2, y2, index])
    t3 = time.perf_counter()
    header = {"id": head["id"], "skipped": False, "w": gw, "h": gh, "det": det,
              "ms": {"dec": round((t1 - t0) * 1000, 1), "net": round((t2 - t1) * 1000, 1),
                     "post": round((t3 - t2) * 1000, 1)}}
    return header, b"".join(packed)


def broadcast_addresses() -> list[str]:
    """Indirizzi di broadcast delle reti IPv4 del PC (Wi-Fi, cavo, hotspot…), letti da `ip -j addr`.
    Uno per rete: un broadcast generico (255.255.255.255) uscirebbe solo dalla rete predefinita."""
    try:
        out = subprocess.run(["ip", "-j", "-4", "addr", "show", "up"], capture_output=True, text=True,
                             timeout=2, check=True).stdout
    except (OSError, subprocess.SubprocessError):
        return ["255.255.255.255"]
    found = []
    for iface in json.loads(out or "[]"):
        if iface.get("ifname") == "lo":
            continue
        for a in iface.get("addr_info", []):
            if a.get("family") != "inet":
                continue
            b = a.get("broadcast") or str(ipaddress.ip_network(f"{a['local']}/{a['prefixlen']}",
                                                                strict=False).broadcast_address)
            if b not in found:
                found.append(b)
    return found or ["255.255.255.255"]


def announce_forever(args, state: dict):
    """Thread dell'annuncio: un pacchetto al secondo su ogni rete; le reti si rileggono ogni 5 s
    (es. il PC si collega all'hotspot dopo l'avvio del server)."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    targets, refreshed = [], 0.0
    while True:
        if time.time() - refreshed > 5:
            targets, refreshed = broadcast_addresses(), time.time()
        msg = MAGIC_ANNOUNCE + json.dumps({
            "v": 1, "name": args.name, "port": args.port, "model": Path(args.model).stem,
            "prec": f"FP{args.quantize}", "busy": state["busy"]}, separators=(",", ":")).encode()
        for t in targets:
            try:
                sock.sendto(msg, (t, args.announce_port))
            except OSError:
                pass  # rete appena sparita: si riprova al giro dopo
        time.sleep(ANNOUNCE_PERIOD_S)


def serve_client(conn: socket.socket, model, args):
    """Un telefono collegato: un thread legge i frame, questo thread esegue la rete."""
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)  # risposte subito, senza ritardo di Nagle
    send_lock = threading.Lock()
    slot = {"frame": None, "closed": False}  # ultimo frame arrivato e non ancora analizzato
    ready = threading.Condition()
    stats = Stats()
    last_tx = [0]  # istante (ns) dell'ultima risposta con risultati inviata (lista: modificabile dal thread)

    def reader():
        prev_end = 0  # fine del frame precedente (ns)
        prev_act = False  # il frame precedente era in azione
        try:
            while True:
                magic = recv_exact(conn, 4)
                rx0 = time.monotonic_ns()  # primo byte del frame (il lettore aspetta sempre su recv)
                if magic != MAGIC_FRAME:
                    raise ConnectionError(f"messaggio non valido: {magic!r}")
                head_len, jpeg_len = struct.unpack(">II", recv_exact(conn, 8))
                head = json.loads(recv_exact(conn, head_len))
                jpeg = recv_exact(conn, jpeg_len)
                rx1 = time.monotonic_ns()
                head["_rx"] = (rx0, rx1)
                # Pausa: in azione il telefono manda un frame appena ha una risposta, quindi più di 300 ms
                # senza dati vuol dire un frame (o una risposta) fermo nel Wi-Fi. A riposo è normale.
                gap = rx0 - prev_end if prev_end else 0
                transfer = rx1 - rx0
                if (prev_act and gap > STALL_NS) or transfer > STALL_NS:
                    stats.stalls += 1
                    since_answer = (rx0 - last_tx[0]) / 1e6 if last_tx[0] else -1
                    print(f"{clock()} | PAUSA prima del frame {head.get('id')}: {gap / 1e6:.0f} ms senza dati, "
                          f"trasferimento {transfer / 1e6:.0f} ms, ultima risposta inviata {since_answer:.0f} ms "
                          f"prima", flush=True)
                prev_end, prev_act = rx1, bool(head.get("act", True))
                with ready:
                    old = slot["frame"]
                    slot["frame"] = (head, jpeg)
                    ready.notify()
                stats.bytes += jpeg_len
                if old is not None:  # vince l'ultimo: il vecchio non verrà analizzato
                    stats.skipped += 1
                    send_answer(conn, send_lock, {"id": old[0]["id"], "skipped": True})
        except (ConnectionError, OSError) as e:
            print(f"Telefono scollegato: {e}", flush=True)
        finally:
            with ready:
                slot["closed"] = True
                ready.notify()

    threading.Thread(target=reader, daemon=True).start()
    while True:
        with ready:
            while slot["frame"] is None and not slot["closed"]:
                ready.wait(timeout=1.0)
            if slot["closed"]:
                break
            head, jpeg = slot["frame"]
            slot["frame"] = None
        try:
            header, masks = analyze(model, args, jpeg, head)
        except ValueError as e:
            print(f"Frame {head.get('id')}: {e}", flush=True)
            header, masks = {"id": head["id"], "skipped": True}, b""
        rx0, rx1 = head["_rx"]
        header["clk"] = {"rx0": rx0, "rx1": rx1, "tx": time.monotonic_ns()}
        try:
            send_answer(conn, send_lock, header, masks)
        except OSError:
            break
        last_tx[0] = header["clk"]["tx"]
        if not header.get("skipped"):
            stats.frames += 1
            stats.dec += header["ms"]["dec"]
            stats.net += header["ms"]["net"]
            stats.post += header["ms"]["post"]
        if args.verbose:
            print(f"{clock()} | frame {head['id']}: {len(header.get('det', []))} ril., griglia "
                  f"{header.get('w')}x{header.get('h')}, {header.get('ms')}, arrivo {(rx1 - rx0) / 1e6:.0f} ms, "
                  f"tempo sul PC {(header['clk']['tx'] - rx1) / 1e6:.0f} ms", flush=True)
        stats.maybe_print()
    conn.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--model", default=str(PROJECT.parent / "models" / "landing_s_1280_v8.pt"))
    ap.add_argument("--imgsz", type=parse_imgsz, default=None, help='es. 1280 o "960,1280" (default: dal modello)')
    ap.add_argument("--device", default=None, help="0 (GPU) o cpu; default: GPU se c'è")
    ap.add_argument("--fp32", action="store_true", help="calcoli a 32 bit invece di 16 (più lento; per confronti)")
    ap.add_argument("--port", type=int, default=5005)
    ap.add_argument("--name", default=socket.gethostname(), help="nome mostrato dal telefono (default: nome del PC)")
    ap.add_argument("--announce-port", type=int, default=5006, help="porta UDP dell'annuncio per la ricerca automatica")
    ap.add_argument("--no-announce", action="store_true", help="non annunciarsi sulla rete (solo indirizzo a mano)")
    ap.add_argument("--verbose", action="store_true", help="una riga per frame")
    args = ap.parse_args()

    model = YOLO(args.model, task="segment")
    if args.imgsz is None:
        args.imgsz = model_imgsz(model, args.model)
    if args.device is None:
        args.device = "0" if torch.cuda.is_available() else "cpu"
    # Precisione dei calcoli sulla GPU: 16 bit di default (tempi quasi dimezzati, rilevazioni praticamente
    # uguali). Sulla CPU Ultralytics usa comunque 32 bit.
    args.quantize = 32 if args.fp32 or args.device == "cpu" else 16
    # Primo predict a vuoto: carica la rete sulla GPU prima che arrivi il telefono (il primo è lento).
    t = time.time()
    model.predict(np.zeros((960, 1280, 3), np.uint8), imgsz=args.imgsz, device=args.device,
                  quantize=args.quantize, verbose=False)
    print(f"Modello {Path(args.model).name}, imgsz {args.imgsz}, device {args.device}, FP{args.quantize} "
          f"(pronto in {time.time() - t:.1f} s)")

    with socket.create_server(("0.0.0.0", args.port)) as server:
        print(f"In ascolto sulla porta {args.port} (Ctrl+C per uscire)", flush=True)
        state = {"busy": False}
        if not args.no_announce:
            # daemon: il thread si chiude da solo con il programma (Ctrl+C)
            threading.Thread(target=announce_forever, args=(args, state), daemon=True).start()
            print(f"Annuncio come \"{args.name}\" sulla porta UDP {args.announce_port}, "
                  f"reti {', '.join(broadcast_addresses())}", flush=True)
        while True:
            conn, addr = server.accept()
            print(f"Telefono collegato da {addr[0]}", flush=True)
            state["busy"] = True
            try:
                serve_client(conn, model, args)  # un telefono alla volta
            finally:
                state["busy"] = False


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nServer chiuso")
