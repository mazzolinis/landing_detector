#!/usr/bin/env python3
"""
Estrai screenshot da un video a cadenza regolare.

Uso: si cambiano video, intervallo e cartella nelle righe di CONFIGURAZIONE qui sotto, poi
    python3 tool/extract_frames.py        (dalla cartella landing_detector)
Lo script non legge argomenti dalla riga di comando.
"""

import cv2
import os
from pathlib import Path

# ──────────────────────────────────────────
#  CONFIGURAZIONE 
# ──────────────────────────────────────────
FILENAME  = "TG_1.mp4"                                                    # nome del video (relativo allo script)
VIDEO_PATH = os.path.join(os.path.expanduser("~"), "Documents", "tchoukball landing project", "train_photos", FILENAME)                  # percorso al video
INTERVAL   = 0.1                                                          # secondi tra due screenshot e l'altro
OUTPUT_DIR = os.path.join(os.path.expanduser("~"), "Documents", "tchoukball landing project", "train_photos", "TG_1")           # cartella di output (relativa allo script)
# ──────────────────────────────────────────
 


def extract_frames(video_path: str, interval: float = 1.0, output_dir: str = "screen"):
    """
    Estrae screenshot da un video a intervalli regolari.

    Args:
        video_path: Percorso al file video.
        interval:   Intervallo in secondi tra uno screenshot e l'altro (default: 1s).
        output_dir: Cartella di output (default: "screen").
    """
    video_path = Path(video_path)
    if not video_path.exists():
        raise FileNotFoundError(f"File video non trovato: {video_path}")

    # Apri il video
    cap = cv2.VideoCapture(str(video_path))
    if not cap.isOpened():
        raise RuntimeError(f"Impossibile aprire il video: {video_path}")

    fps        = cap.get(cv2.CAP_PROP_FPS)
    tot_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
    duration   = tot_frames / fps if fps > 0 else 0

    print(f"Video:     {video_path.name}")
    print(f"FPS:       {fps:.2f}")
    print(f"Durata:    {duration:.1f}s  ({tot_frames} frame)")
    print(f"Intervallo: ogni {interval}s")

    # Crea la cartella di output
    out_dir = Path(output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    print(f"Output:    {out_dir.resolve()}\n")

    # Calcola i frame da catturare
    frame_interval = fps * interval
    frame_indices  = [round(i * frame_interval) for i in range(int(tot_frames / frame_interval) + 1)]
    frame_indices  = [f for f in frame_indices if f < tot_frames]

    saved = 0
    for frame_idx in frame_indices:
        cap.set(cv2.CAP_PROP_POS_FRAMES, frame_idx)
        ret, frame = cap.read()
        if not ret:
            print(f"  ⚠️  Impossibile leggere il frame {frame_idx}, salto.")
            continue

        timestamp = frame_idx / fps
        minutes   = int(timestamp // 60)
        seconds   = timestamp % 60
        # es. TG_1_00m04.000s.jpg: nome del video senza estensione, istante del frame, .jpg
        filename  = out_dir / f"{Path(FILENAME).stem}_{minutes:02d}m{seconds:06.3f}s.jpg"

        cv2.imwrite(str(filename), frame, [cv2.IMWRITE_JPEG_QUALITY, 95])
        print(f"  ✓  {filename.name}  (frame {frame_idx}, t={timestamp:.2f}s)")
        saved += 1

    cap.release()
    print(f"\nCompletato! {saved} screenshot salvati in '{out_dir.resolve()}'")



if __name__ == "__main__":
    extract_frames(VIDEO_PATH, INTERVAL, OUTPUT_DIR)
