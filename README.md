# Reel

A video editor for Mac that lets you point at what you want Astra to change.

[**Download for Mac**](https://github.com/mpl1018/reel/releases/download/v0.12.0/Reel-0.12.0.zip) · [Try the interactive demo](https://marcopatino.dev/reel) · [Watch 30 seconds in Reel](https://raw.githubusercontent.com/mpl1018/reel/main/docs/reel-demo.mp4) · [Guía en español](docs/guide.es.md)

I gave Astra a rough recording of a Kapso tutorial and asked it to edit the video. It nailed the first cut. Then I spent more time explaining *which* chat bubble I meant than explaining what I wanted to do to it.

My cursor was already on the bubble. So I built Reel.

[![Animated walkthrough. Draw a box behind the car, ask Astra for sparks, continue the same chat in Codex and get the sound back on its own track.](docs/reel-workflow.gif)](https://marcopatino.dev/reel#internals)

## One project, one Codex chat

1. **In Reel**, pause and draw a box behind the car. Type “add sparks here” and hit **Send** with Codex on. Reel includes the frame, the time and the coordinates. You can also drag across the timeline to mark a range.
2. **Open in Codex** and type “give them a little crackle too.” It’s the same thread. Astra can run code and use the files in the project, including any Blender scenes you’ve added.
3. **Back in Reel**, preview the result. With the sound on its own track you can slide it a few frames earlier without moving the sparks. **Apply** saves a new version.

Reel and Codex share a working copy in `~/Movies/Reel`. Codex can read full source clips, muted tracks, hidden layers and other notes. Selecting a note tells it what to edit. [See what each mode shares](docs/guide.md#project-files).

## Run it on your Mac

**macOS 15+ · Apple silicon and Intel.** The [download](https://github.com/mpl1018/reel/releases/latest) is signed with my Developer ID. Apple hasn’t notarized it yet, so macOS may block it on first launch.

Open **Low Tide** to try the editor offline. For the shared chat, sign in with `codex login` and use the Codex desktop app on the same Mac. You can also turn Codex off and choose **Connect ChatGPT** to use a supported ChatGPT plan. Reel picks GPT-6.3 Astra when it’s available on your account.

[Editing guide](docs/guide.md) · [Fast preview](docs/guide.md#fast-preview) · [What gets sent](docs/guide.md#what-gets-sent)

### Build from source

Reel uses SwiftUI and AVFoundation. Install Xcode 16.4 or later and its command line tools.

```sh
git clone https://github.com/mpl1018/reel.git
cd reel
swift test
bash scripts/build.sh
open output/Reel.app
```

The build script signs the app locally and bundles the sample clips and the ReelDraw helper.

### Follow an edit through the code

| Step | Where to look |
| --- | --- |
| Store a note, time range and normalized rectangle | [Project.swift](Sources/Reel/Project.swift) |
| Write the reference frames and `Context.json` | [AgentEdit.swift](Sources/Reel/AgentEdit.swift) |
| Share the working copy and resume the chat | [SharedWorkspace.swift](Sources/Reel/SharedWorkspace.swift) · [ProjectChat.swift](Sources/Reel/ProjectChat.swift) |
| Inspect a Blender scene and render frames | [AgentBlender.swift](Sources/Reel/AgentBlender.swift) |
| Read returned tracks for preview | [EditableHandoff.swift](Sources/Reel/EditableHandoff.swift) |

## License

Reel's source code is available under the [Apache License 2.0](LICENSE).
