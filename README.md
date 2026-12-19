# Reel

**Pause on a frame, draw a box, and tell GPT what should happen there.**

I built Reel while editing a video for Kapso. GPT-6.3-Astra was great at video editing. The tedious part was telling it exactly *when* and *where* I wanted something to happen. I'd pause the video, copy the timestamp, take a screenshot, and try to explain which of several green chat bubbles I meant.

With Reel, I can draw a box around the message and type “Slam the robot through this message.” The note carries the time and the box with it.

[![A box marks a WhatsApp message in Reel. A ninja fox then knocks a blue robot through that exact message.](docs/reel-demo.gif)](https://raw.githubusercontent.com/mpl1018/reel/main/docs/reel-demo.mp4)

[Watch the full 30-second demo](https://raw.githubusercontent.com/mpl1018/reel/main/docs/reel-demo.mp4) · [Guía en español](docs/guide.es.md)

## Run it on your Mac

[Download Reel for Mac](https://marcopatino.dev/reel) · macOS 15+ · Apple silicon and Intel. The download is signed with my Developer ID. It hasn’t been notarized yet, so macOS may block it on first launch.

Reel is a native SwiftUI and AVFoundation editor. To build it from source, install Xcode 16.4 or later and its command line tools.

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
2. Drag a box over the area you mean. Drag along the timeline ruler to mark a range, or use **Shift-drag** on a track. For a single timestamp, press **⇧⌘M**.
3. Type next to the box. Click **Send** to submit it with your current message and selected notes, or **Save** to attach it and keep marking frames.
4. Leave **Codex** on to work with the [full project](#one-project-one-codex-chat). For the built-in tools, turn it off and choose **Connect ChatGPT** to use your ChatGPT plan if supported. Reel selects GPT-6.3-Astra when it appears in your account's model list. You can also use your own separately billed API key under **Advanced options**.
5. Select the notes you want to send and click **Send**. Use **Show original** to compare, then **Apply** to save a new version or **Discard** to keep the current cut.

## Fast preview

With **Codex** off, turn on **Fast preview** above the message box to render generated layers and Low Tide scenes at half preview resolution. **Render & Apply** runs the full render locally using the same geometry and timing. Discarding skips the final render. Regular cuts and imported tracks use the normal preview.

## One project, one Codex chat

Use **Send** with **Codex** on, then **Open in Codex** to continue on desktop. Reel remembers the thread when you reopen the project. You can also start on desktop with that button. Send the first message there before switching back. Finish one turn before starting another. Use **Project files → New Chat** to start over with the same files.

Reel uses a local Codex CLI signed in with `codex login`. It looks in the Homebrew bin directories, `~/.local/bin` and the desktop app bundles. Use a recent CLI with `exec resume` and `app-server` support. The CLI has its own login, separate from the built-in editor. Reel enables Codex by default when it detects a local CLI session and remembers your choice. Desktop and Reel need the same local Codex home. Activity shows requests made in this Reel session. Open the chat on desktop for the full conversation.

### Project files

Reel maintains a working copy under `~/Movies/Reel`. Saves update the timeline, versions, notes and media library. Codex can read full source clips, including trimmed footage, hidden layers, muted audio, original attachments and available Blender scenes. A selection tells Codex which notes to act on. Other project notes remain visible. Codex can send context and tool results to the model. Commands started from Reel run with the CLI workspace-write sandbox.

With Codex on, import a dedicated project folder to include its supporting files, or drop files into the message box. Importing an individual movie also picks up common matching files such as `shot.blend` and `shot.srt`. Use **+ → Add Project Files…** for anything stored elsewhere. Only add trusted material you want to share. Hidden files, some credential filenames and dependency caches are skipped. A movie alone contains no editable 3D geometry.

**Project files → Show Project Folder** opens the shared copy. Keep reusable scripts, textures, fonts and other assets in `Sources/`. Both clients see the same working files. Changes there stay separate from external originals. Sessions, attachments and renders persist on disk. **File → Disconnect Codex Folder** stops updates and leaves the folder intact.

### Review edits

Reel reads the returned tracks after each turn. For desktop edits, the folder README explains how to return separate video, voice, music and effects through `Inbox/Tracks.json`. Reel previews them automatically on the matching version when the editor is idle. Compare with **Show original**, then **Apply** or **Discard**.

During turns sent from Reel, the Blender tool can inspect animated bounds, trace rays, adjust transforms and render selected frames. It runs with Blender's embedded auto-execution disabled. Use **Show Blender File** on a returned track to inspect its scene.

**Export → Share with ChatGPT…** still prepares a separate video export and a return shortcut. Choose **Video only** to keep the project files out of that export.

## What gets sent

With Codex off, Reel sends the instructions, selected notes, timeline details and relevant conversation context to OpenAI. The model can request up to 12 timeline frames for inspection. Explicit attachments, generated layer code and preview frames for review can also be included. Reel samples video frames locally and leaves the full video and audio on your Mac during this flow.

A box marks a region on one frame. Motion between samples is estimated, so check the preview when the camera or subject moves. Reel projects reference media on disk. Keep the originals and generated layers with your project, or use **File → Relink Media** if you move them.

## License

Reel's source code is available under the [Apache License 2.0](LICENSE).
