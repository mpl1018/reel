# Reel

**Pause on a frame, draw a box, and tell GPT what should happen there.**

I built Reel while editing a video for Kapso. GPT-6.3-Astra was great at video editing. The tedious part was telling it exactly *when* and *where* I wanted something to happen. I'd pause the video, copy the timestamp, take a screenshot, and try to explain which of several green chat bubbles I meant.

With Reel, I can draw a box around the message and type “Slam the robot through this message.” The note carries the time and the box with it.

[![A box marks a WhatsApp message in Reel. A ninja fox then knocks a blue robot through that exact message.](docs/reel-demo.gif)](https://raw.githubusercontent.com/mpl1018/reel/main/docs/reel-demo.mp4)

[Watch the full 30-second demo](https://raw.githubusercontent.com/mpl1018/reel/main/docs/reel-demo.mp4) · [Guía en español](docs/guide.es.md)

## Three notes, one fight

I used a screen recording from a Kapso tutorial. These are the three notes I sent together in Reel, with a request for an arcade-style fight.

| Frame time | What I marked | What I typed |
| --- | --- | --- |
| 3.40 s | My webcam | Make a red ninja fox leap out of my webcam. |
| 4.60 s | The space above the message | Bring in a blue robot from the left. Have them fight here. |
| 7.30 s | The green message that says “I think it's broken” | Slam the robot through this message. Shatter it into pieces. |

Reel recorded the times as I marked each frame. Astra inspected 12 frames and wrote an animation that Reel rendered as a transparent layer. The flying shards and a patch of matching wallpaper create the illusion that the message breaks. The original video stays intact.

The demo recreates the cursor movements and typing in Reel's interface and skips the generation wait. The final shot is the edit I applied in Reel.

## Run it on your Mac

Reel is a native SwiftUI and AVFoundation editor for macOS 15 or later. To build it from source, install Xcode 16.4 or later and its command line tools.

```sh
git clone https://github.com/mpl1018/reel.git
cd reel
swift test
bash scripts/build.sh
open output/Reel.app
```

The build script signs the app locally and bundles the sample clips and the ReelDraw helper. You can try **Low Tide**, edit clips, add notes and export without signing in. Blender is optional for 3D effects. The fight above uses the built-in 2D renderer.

## Try it with your footage

1. Drag a video into Reel. Pause and use the arrow keys to find the frame.
2. Drag a box over the area you mean. For a note about timing alone, press **⇧⌘M**.
3. Type your instruction and press **Return**. Repeat for other moments.
4. Choose **Connect ChatGPT** to use your ChatGPT plan if supported. Reel selects GPT-6.3-Astra when it appears in your account's model list. You can also use your own separately billed API key under **Advanced options**.
5. Select the notes you want to send and click **Send**. Use **Show original** to compare, then **Apply** to save a new version or **Discard** to keep the current cut.

## What gets sent

When you request an AI edit, Reel sends the instructions, selected notes, timeline details and relevant conversation context to OpenAI. The model can request up to 12 timeline frames for inspection. Explicit attachments, generated layer code and preview frames for review can also be included. Reel samples video frames locally and leaves the full video and audio on your Mac during this flow.

A box marks a region on one frame. Motion between samples is estimated, so check the preview when the camera or subject moves. Reel projects reference media on disk. Keep the originals and generated layers with your project, or use **File → Relink Media** if you move them.

## License

Reel's source code is available under the [Apache License 2.0](LICENSE).
