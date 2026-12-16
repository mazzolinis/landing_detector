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
                   raddrizzare il JPEG), "masks" (classi di cui servono le maschere, "*" = tutte)}
  PC → telefono, una risposta per ogni frame, nello stesso ordine:
    "LDR1" | u32 lunghezza intestazione | u32 lunghezza maschere | intestazione JSON | maschere
    intestazione: {"id", "skipped", "w", "h" (griglia delle maschere), "ms": {"dec", "net", "post"},
                   "det": [[classe, conf, x1, y1, x2, y2 (normalizzati sul frame dritto), n. maschera o -1]]}
    maschere: una dopo l'altra, w*h bit riga per riga (numpy.packbits), ognuna arrotondata al byte.

Il telefono tiene al massimo 2 frame in viaggio e ne manda un altro solo quando arriva una
risposta, quindi qui non si forma una coda. Se comunque arrivasse un frame mentre un altro aspetta
ancora la rete, vince l'ultimo e quello vecchio riceve una risposta "skipped" (il telefono aspetta
una risposta per ogni frame).

Stessa rete, soglie e griglia di tool/replay_video.py: confidenza 0.25, IoU 0.5, al massimo 30
rilevamenti; maschere a 1/4 della risoluzione della rete, senza il bordo del letterbox (frame
1280x960 con la s a 1280 → griglia 320x240). Un riepilogo ogni 10 s sul terminale.
"""

import argparse
import json
import socket
import struct
import sys
import threading
import time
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
SUMMARY_PERIOD_S = 10.0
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


class Stats:
    """Medie ogni 10 s: frame/s, dimensione dei JPEG, banda, tempi di decodifica, rete e post."""

    def __init__(self):
        self.reset()

    def reset(self):
        self.start = time.time()
        self.frames = self.skipped = self.bytes = 0
        self.dec = self.net = self.post = 0.0

    def maybe_print(self):
        s = time.time() - self.start
        if s < SUMMARY_PERIOD_S:
            return
        n = max(self.frames, 1)
        print(f"{time.strftime('%H:%M:%S')} | {self.frames / s:.1f} frame/s ({self.skipped} saltati) | "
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
                      verbose=False)[0]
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


def serve_client(conn: socket.socket, model, args):
    """Un telefono collegato: un thread legge i frame, questo thread esegue la rete."""
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)  # risposte subito, senza ritardo di Nagle
    send_lock = threading.Lock()
    slot = {"frame": None, "closed": False}  # ultimo frame arrivato e non ancora analizzato
    ready = threading.Condition()
    stats = Stats()

    def reader():
        try:
            while True:
                magic = recv_exact(conn, 4)
                if magic != MAGIC_FRAME:
                    raise ConnectionError(f"messaggio non valido: {magic!r}")
                head_len, jpeg_len = struct.unpack(">II", recv_exact(conn, 8))
                head = json.loads(recv_exact(conn, head_len))
                jpeg = recv_exact(conn, jpeg_len)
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
        try:
            send_answer(conn, send_lock, header, masks)
        except OSError:
            break
        if not header.get("skipped"):
            stats.frames += 1
            stats.dec += header["ms"]["dec"]
            stats.net += header["ms"]["net"]
            stats.post += header["ms"]["post"]
        if args.verbose:
            print(f"frame {head['id']}: {len(header.get('det', []))} ril., griglia {header.get('w')}x{header.get('h')}, "
                  f"{header.get('ms')}", flush=True)
        stats.maybe_print()
    conn.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--model", default=str(PROJECT.parent / "models" / "landing_s_1280_v8.pt"))
    ap.add_argument("--imgsz", type=parse_imgsz, default=None, help='es. 1280 o "960,1280" (default: dal modello)')
    ap.add_argument("--device", default=None, help="0 (GPU) o cpu; default: GPU se c'è")
    ap.add_argument("--port", type=int, default=5005)
    ap.add_argument("--verbose", action="store_true", help="una riga per frame")
    args = ap.parse_args()

    model = YOLO(args.model, task="segment")
    if args.imgsz is None:
        args.imgsz = model_imgsz(model, args.model)
    if args.device is None:
        args.device = "0" if torch.cuda.is_available() else "cpu"
    # Primo predict a vuoto: carica la rete sulla GPU prima che arrivi il telefono (il primo è lento).
    t = time.time()
    model.predict(np.zeros((960, 1280, 3), np.uint8), imgsz=args.imgsz, device=args.device, verbose=False)
    print(f"Modello {Path(args.model).name}, imgsz {args.imgsz}, device {args.device} "
          f"(pronto in {time.time() - t:.1f} s)")

    with socket.create_server(("0.0.0.0", args.port)) as server:
        print(f"In ascolto sulla porta {args.port} (Ctrl+C per uscire)", flush=True)
        while True:
            conn, addr = server.accept()
            print(f"Telefono collegato da {addr[0]}", flush=True)
            serve_client(conn, model, args)  # un telefono alla volta


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nServer chiuso")
