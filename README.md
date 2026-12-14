# Doctor Strange Portal

A real-time hand-gesture visual inspired by the portals in **Doctor Strange**. The project uses MediaPipe to track hand landmarks from a webcam, then draws a glowing orange portal, sparks, and particle trails in front of the camera feed.

The repository includes two implementations:

- **Browser version:** `index.html` and `sketch.js`
- **Processing version:** `DoctorStrange.pde` with `bridge.py` for webcam tracking

Both versions provide a mouse fallback when the camera or hand-tracking model is unavailable.

## Features

- Real-time webcam hand landmark tracking
- Sling gesture recognition for drawing portal traces
- Automatic circular trace detection
- Animated opening, rotating, and closing portal
- Orange glow and ring effects
- Spark particles and camera overlay
- Support for drawing with a left or right hand
- Mouse mode for use without a webcam

## Requirements

### Browser version

- A modern browser with webcam support
- Permission to use the webcam
- An internet connection for:
  - the p5.js library
  - the MediaPipe Tasks Vision library
  - the MediaPipe hand-landmarker model
- `index.html`, `sketch.js`, and an internet connection

Recommended: Chrome or Edge.

### Processing + Python version

- Processing 4
- Python 3
- A webcam
- Python packages listed in `requirement.txt`

Install the Python dependencies from the project directory:

```powershell
py -m pip install -r requirement.txt
```

## Run the Browser Version

1. Open a terminal in the project directory.
2. Start a local web server:

   ```powershell
   py -m http.server 8000
   ```

3. Open [http://localhost:8000](http://localhost:8000) in a browser.
4. Allow the browser to access your webcam.
5. Wait for the hand-landmarker model to finish loading.

You can stop the server with `Ctrl+C`.

Using a local HTTP server is recommended. Some browsers restrict webcam access or MediaPipe loading on pages opened directly with a `file://` URL.

## Run the Processing Version

1. Install the Python packages:

   ```powershell
   py -m pip install -r requirement.txt
   ```

2. Start the bridge:

   ```powershell
   py bridge.py
   ```

   On the first run, `bridge.py` downloads `hand_landmarker.task` into the project directory. It then waits for Processing on `127.0.0.1:5005`.

3. Open `DoctorStrange.pde` in Processing.
4. Press **Run** in Processing.

Keep both the Python bridge terminal and Processing open while using the application.

If the bridge cannot find the webcam, verify that camera access is enabled and that another application is not exclusively using it.

## How to Use

### Draw a portal

Use the drawing hand to form a **sling gesture**:

- Keep the index and middle fingers extended.
- Keep the ring and pinky fingers folded.

Move the extended fingers in a circular motion with the second hand held in a sling pose as an anchor. A glowing trail appears while the gesture is being tracked. Once the program recognizes a sufficiently circular trace, the portal opens.

The program must detect a complete-enough circle with a radius of at least 30 pixels. The drawing trace is kept for the most recent 4 seconds.

### Close the portal

- Hold a **fist** gesture for about 0.5 seconds, or
- Press **C**.

The portal then closes with an animated shrinking effect.

### Mouse mode

Mouse mode is useful for testing or when the webcam is unavailable.

#### Browser version

- Press **M** to turn mouse mode on or off.
- Hold the left mouse button to draw.
- Hold **F** to close the portal while it is open.

#### Processing version

Mouse mode is used automatically if the Python bridge is not connected.

- Hold the left mouse button to draw.
- Hold **F** to close the portal while it is open.

## Keyboard Controls

| Key | Browser | Processing | Action |
| --- | --- | --- | --- |
| `C` | Yes | Yes | Close the active portal |
| `H` | Yes | Yes | Swap the left/right drawing hand |
| `M` | Yes | No | Toggle browser mouse mode |
| `F` | Yes | Yes | Hold to close a portal with the keyboard |
| `Q` / `Esc` | Yes | `Q` only | Stop and release resources |

## Project Structure

| File | Purpose |
| --- | --- |
| `index.html` | Loads p5.js and starts the browser sketch |
| `sketch.js` | Browser implementation, gesture tracking, particles, and portal rendering |
| `DoctorStrange.pde` | Processing/Java implementation of the application |
| `bridge.py` | Connects the webcam and MediaPipe Python tracker to Processing through TCP |
| `requirement.txt` | Python dependencies for the Processing bridge |
| `README.md` | Project documentation |

## Troubleshooting

### The camera view is empty

- Allow webcam access in the browser or operating system.
- Confirm that the webcam is not in use by another application.
- For Processing, make sure `bridge.py` is running and has connected successfully.
- Change the webcam source in the OS if a virtual camera is selected.

### The Processing bridge says it is waiting

Start the Processing sketch after `bridge.py`. Processing should connect to `127.0.0.1:5005`, after which the bridge begins webcam capture.

### No hands are detected

- Use good, even lighting.
- Keep your hands fully visible to the camera.
- Face the palm toward the camera.
- Move far enough away that all fingers fit in the frame.

### The portal does not open

- Draw one continuous, near-circular shape.
- Use the index and middle-finger sling gesture.
- Hold the anchor gesture steady with the opposite hand if needed.
- Press `H` to switch which hand is used for drawing.

## Credits

This project is an interactive computer graphics demonstration using p5.js, Processing, OpenCV, and MediaPipe.
