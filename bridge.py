"""
This file is to bridge between Processing and the webcam via local TCP
How to run:
1. pip install requirement.txt
2. python bridge.py
3. run .pde file
"""
import os
import socket
import struct
import time
import urllib.request

import cv2
import mediapipe as mp

HOST, PORT = "127.0.0.1", 5005
W, H = 640, 480
MODEL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "hand_landmarker.task")
MODEL_URL = ("https://storage.googleapis.com/mediapipe-models/hand_landmarker/"
             "hand_landmarker/float16/1/hand_landmarker.task")


def main():
    if not os.path.exists(MODEL):
        print("Downloading model...")
        urllib.request.urlretrieve(MODEL_URL, MODEL)

    vision = mp.tasks.vision
    options = vision.HandLandmarkerOptions(
        base_options=mp.tasks.BaseOptions(model_asset_path=MODEL),
        running_mode=vision.RunningMode.VIDEO,
        num_hands=2,
        min_hand_detection_confidence=0.6,
        min_hand_presence_confidence=0.6,
        min_tracking_confidence=0.6,
    )

    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((HOST, PORT))
    server.listen(1)
    print(f"Waiting for Processing in {HOST}:{PORT} ...")
    conn, _ = server.accept()

    cap = cv2.VideoCapture(0)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, W)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, H)
    t0, last_ts = time.perf_counter(), -1

    try:
        with vision.HandLandmarker.create_from_options(options) as lm:
            while True:
                ok, frame = cap.read()
                if not ok:
                    break
                frame = cv2.flip(cv2.resize(frame, (W, H)), 1)
                ts = max(int((time.perf_counter() - t0) * 1000), last_ts + 1)
                last_ts = ts
                rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
                res = lm.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb), ts)

                # Format (big-endian): number of hands, 63 floats per hand, JPEG long, JPEG
                packet = struct.pack(">i", len(res.hand_landmarks))
                for hand in res.hand_landmarks:
                    packet += struct.pack(">63f", *[v for p in hand for v in (p.x, p.y, p.z)])
                jpg = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, 80])[1].tobytes()
                conn.sendall(packet + struct.pack(">i", len(jpg)) + jpg)
    except (BrokenPipeError, ConnectionError):
        print("Processing Disconnected.")
    finally:
        cap.release()
        conn.close()
        server.close()


if __name__ == "__main__":
    main()
