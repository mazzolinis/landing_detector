#!/usr/bin/env python3
"""Analizza un video sul PC con la stessa rete del telefono e salva le rilevazioni in un file JSON.

Il file viene poi letto da tool/replay_test.dart, che lo fa passare nella stessa LandingLogic
dell'app (calibrazione della zona, piedi, punteggio, allarmi). Così si possono provare video e
costanti senza telefono e ripetere lo stesso test quante volte si vuole.

Uso (dalla cartella "tchoukball landing project", con il venv attivo):
    unset PYTHONPATH
    source .venv/bin/activate
    python landing_detector/tool/replay_video.py test_videos/*.mp4     # uno o più video

Opzioni utili:
    --model models/landing_n640_v6.tflite   rete da usare (default: la stessa dell'app);
                                             anche un .pt (es. models/landing_s_1280_v8.pt)
    --imgsz 1280  oppure  --imgsz 960,1280   risoluzione della rete (altezza,larghezza); di solito
                                             non serve: si ricava dal modello (vedi model_imgsz)
    --device cpu / 0                         CPU o GPU (default: GPU per i .pt se c'è, CPU per i .tflite)
    --cycle-ms 45                            un'analisi ogni 45 ms, come il telefono dal vivo
    --all-frames                             analizza tutti i frame (il punteggio scatta prima!)
    --start 10 --end 40                      solo un tratto del video (secondi)

Confronto tra reti (pipeline P, passo P0): stesso video, un JSON per rete (il nome del file
contiene il nome del modello), poi replay_test.dart su tutta la cartella:
    python landing_detector/tool/replay_video.py test_videos/*.mp4 --model models/landing_s_1280_v8.pt

Cosa imita del telefono:
- stessa rete (.tflite), confidenza 0.25, IoU 0.5, al massimo 30 rilevamenti, NMS per classe;
- maschere sulla stessa griglia: 1/4 della risoluzione della rete, senza il bordo del letterbox
  (es. video 16:9 → 160x90 celle a 640, 320x180 a 1280; la camera del telefono, 4:3, dà 160x120);
- ritmo: si analizza un frame ogni --cycle-ms, prendendo l'ultimo frame disponibile in quel
  momento, come fa la camera dal vivo;
- maschere solo per portatori e zona (la palla, come nell'app, arriva senza maschera).
Differenze: qui la rete gira sulla CPU o sulla GPU del PC, non sulla GPU del telefono (numeri quasi
uguali), e il campo inquadrato è quello del video (16:9), non quello della camera dell'app (4:3).
Con un .pt Ultralytics riduce il bordo del letterbox al minimo (es. 16:9 a 640 → 640x384 invece di
640x640): la griglia del frame non cambia, perché il ritaglio si calcola dalla forma vera delle
maschere (content_rect).
"""

import argparse
import json
import time
from pathlib import Path

import re

import cv2
import numpy as np
import torch
from ultralytics import YOLO

PROJECT = Path(__file__).resolve().parents[1]  # cartella landing_detector
DEFAULT_MODEL = PROJECT.parent / "models" / "landing_n640_v6.tflite"
CONF = 0.25  # come confidenceThreshold dell'app
IOU = 0.5  # come defaultIouThreshold del plugin
MAX_DET = 30  # come numItemsThreshold del plugin
MASK_CLASSES = {"carrier_ground", "carrier_jump", "forbidden_area"}


def rle(mask: np.ndarray) -> str:
    """Maschera 0/1 → lunghezze alternate di 0 e di 1 (riga per riga, partendo dagli 0).

    Esempio: 0 0 1 1 1 0 → "2,3,1". Molto più compatto di una lista di celle.
    """
    flat = mask.reshape(-1).astype(np.uint8)
    change = np.flatnonzero(np.diff(flat)) + 1  # posizioni in cui il valore cambia
    runs = np.diff(np.concatenate(([0], change, [flat.size]))).tolist()
    if flat.size and flat[0] == 1:
        runs = [0] + runs  # si parte sempre da un tratto di 0 (anche lungo 0)
    return ",".join(map(str, runs))


def content_rect(h0: int, w0: int, h_in: int, w_in: int):
    """Parte dell'ingresso della rete (h_in x w_in) occupata dall'immagine h0 x w0; il resto è il
    bordo del letterbox.

    Stessa formula di Ultralytics (LetterBox): scala per far stare l'immagine, bordo diviso a metà.
    h_in x w_in è la forma vera delle maschere (= ingresso della rete): 640x640 per un .tflite
    quadrato, 480x640 per uno rettangolare, la misura minima (es. 384x640) per un .pt.
    """
    gain = min(h_in / h0, w_in / w0)
    nw, nh = round(w0 * gain), round(h0 * gain)
    left = round((w_in - nw) / 2 - 0.1)
    top = round((h_in - nh) / 2 - 0.1)
    return top, left, nh, nw


def model_imgsz(model, path: str):
    """Risoluzione con cui usare la rete: [altezza, larghezza] oppure un solo lato (quadrato).

    - .pt: quella dell'addestramento (salvata nel file): training e uso devono coincidere;
    - .tflite: dal nome, secondo la convenzione del progetto: landing_<arch><L>x<A>_v<N>
      (L = larghezza, A = altezza) oppure landing_<arch><lato>_v<N>.
    """
    if path.endswith(".pt"):
        return model.overrides.get("imgsz", 640)
    m = re.search(r"_[a-z]+(\d+)x(\d+)_v\d+", Path(path).stem)
    if m:
        return [int(m.group(2)), int(m.group(1))]  # Ultralytics vuole (altezza, larghezza)
    m = re.search(r"_[a-z]+_?(\d+)_v\d+", Path(path).stem)
    return int(m.group(1)) if m else 640


def parse_imgsz(text: str):
    """--imgsz "1280" → 1280; "960,1280" → [960, 1280] (altezza, larghezza)."""
    parts = [int(v) for v in text.split(",")]
    return parts[0] if len(parts) == 1 else parts


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("videos", nargs="+", help="uno o più video")
    ap.add_argument("--model", default=str(DEFAULT_MODEL))
    ap.add_argument("--imgsz", type=parse_imgsz, default=None, help='es. 1280 o "960,1280" (default: dal modello)')
    ap.add_argument("--device", default=None, help="cpu, 0 (GPU); default: GPU per i .pt se c'è")
    ap.add_argument("--cycle-ms", type=float, default=45.0, help="ms tra due analisi (telefono: ~45)")
    ap.add_argument("--all-frames", action="store_true", help="analizza tutti i frame")
    ap.add_argument("--start", type=float, default=0.0, help="secondo di inizio")
    ap.add_argument("--end", type=float, default=None, help="secondo di fine")
    ap.add_argument("--out", default=None, help="file JSON (solo con un video; default: data_logs/replay/<video>__<rete>.json)")
    args = ap.parse_args()
    if args.out and len(args.videos) > 1:
        raise SystemExit("--out si può usare solo con un video")
    model = YOLO(args.model, task="segment")
    if args.imgsz is None:
        args.imgsz = model_imgsz(model, args.model)
    if args.device is None:
        # LiteRT gira sulla CPU; un .pt va sulla GPU NVIDIA se c'è (molto più veloce a 1280)
        args.device = "0" if args.model.endswith(".pt") and torch.cuda.is_available() else "cpu"
    print(f"Modello {Path(args.model).name}, imgsz {args.imgsz}, device {args.device}")
    for v in args.videos:
        analyze(Path(v), model, args)
    print("Ora, dalla cartella landing_detector:\n  flutter test tool/replay_test.dart --dart-define=REPLAY=data_logs/replay")


def analyze(video: Path, model, args):
    """Analizza un video e salva il JSON."""
    print(f"== {video}")
    cap = cv2.VideoCapture(str(video))  # OpenCV raddrizza da solo i video verticali
    if not cap.isOpened():
        raise SystemExit(f"Impossibile aprire il video: {video}")
    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
    cycle = 1000.0 / fps if args.all_frames else args.cycle_ms
    end_s = args.end if args.end is not None else total / fps

    out = Path(args.out) if args.out else PROJECT / "data_logs" / "replay" / f"{video.stem}__{Path(args.model).stem}.json"
    out.parent.mkdir(parents=True, exist_ok=True)

    frames = []
    grid = None
    frame_size = None
    net_in = None  # forma vera dell'ingresso della rete (altezza, larghezza), dalle maschere
    next_t = args.start  # istante (s) della prossima analisi
    index = -1
    t_start = time.time()
    while True:
        ok = cap.grab()  # legge il frame successivo senza ancora convertirlo
        if not ok:
            break
        index += 1
        t = index / fps
        if t > end_s:
            break
        # Dal vivo si analizza l'ultimo frame arrivato quando la rete si libera: qui si prende
        # il frame che copre l'istante next_t (quello in corso tra t e t + 1/fps).
        if t + 1.0 / fps <= next_t:
            continue
        ok, img = cap.retrieve()
        if not ok:
            break
        next_t = max(next_t + cycle / 1000.0, t)

        h0, w0 = img.shape[:2]
        frame_size = [w0, h0]
        r = model.predict(img, imgsz=args.imgsz, conf=CONF, iou=IOU, max_det=MAX_DET,
                          device=args.device, verbose=False)[0]

        dets = []
        masks = None if r.masks is None else r.masks.data.cpu().numpy()  # (n, altezza, larghezza), 0/1
        if masks is not None:
            net_in = masks.shape[1:]
            top, left, nh, nw = content_rect(h0, w0, *net_in)
        for k in range(len(r.boxes)):
            cls = r.names[int(r.boxes.cls[k])]
            conf = round(float(r.boxes.conf[k]), 3)
            x1, y1, x2, y2 = (float(v) for v in r.boxes.xyxyn[k])
            m = None
            if masks is not None and cls in MASK_CLASSES:
                # Si toglie il bordo del letterbox e si prende il centro di ogni blocco 4x4:
                # è la stessa griglia (1/4 della rete) che il plugin manda all'app.
                cell = masks[k, top:top + nh, left:left + nw][2::4, 2::4]
                grid = [cell.shape[1], cell.shape[0]]
                m = rle(cell > 0)
            dets.append([cls, conf, round(x1, 4), round(y1, 4), round(x2, 4), round(y2, 4), m])
        frames.append({"t": round(t - args.start, 3), "i": index, "d": dets})

        if len(frames) % 50 == 0:
            spent = time.time() - t_start
            print(f"  {t:6.1f} s di video, {len(frames)} frame analizzati ({spent:.0f} s)", flush=True)

    cap.release()
    if grid is None and frame_size:  # nessuna maschera nel video: griglia stimata da imgsz
        side = max(args.imgsz) if isinstance(args.imgsz, list) else args.imgsz
        top, left, nh, nw = content_rect(frame_size[1], frame_size[0], side, side)
        grid = [len(range(2, nw, 4)), len(range(2, nh, 4))]
    data = {
        "video": str(video),
        "model": str(args.model),
        "imgsz": args.imgsz,
        "net_input": list(net_in) if net_in else None,
        "device": args.device,
        "fps": fps,
        "frame_size": frame_size,
        "grid": grid,
        "cycle_ms": cycle,
        "start_s": args.start,
        "frames": frames,
    }
    out.write_text(json.dumps(data, separators=(",", ":")))
    print(f"Fatto: {len(frames)} frame analizzati su {index + 1} in {time.time() - t_start:.0f} s, "
          f"griglia {grid}, ingresso rete {net_in}, video {frame_size} a {fps:.1f} fps")
    print(f"Salvato in {out}")


if __name__ == "__main__":
    main()
