# RadialDrop

RadialDrop is a macOS menu bar app for converting, editing, and sharing files from a radial wheel. Drag files in Finder, tap a modifier key, then drop onto a slice.

**[Download RadialDrop for macOS](https://github.com/sarthakpandit004/RadialDrop/releases/latest)**

## Install

1. Download `RadialDrop-0.2.0.zip` from the [latest release](https://github.com/sarthakpandit004/RadialDrop/releases/latest).
2. Unzip it and move `RadialDrop.app` to Applications.
3. Open the app. If macOS blocks it because it is not notarized, right-click `RadialDrop.app` and choose **Open**.
4. Allow Accessibility if RadialDrop asks. The wheel needs it on some Macs so it can appear during a drag.

Requires macOS 13 or later.

## Use

| Action | How |
| --- | --- |
| Convert formats | Drag files, tap **Shift** |
| Edit, compress, or make send-ready | Drag files, tap **Command** |
| Share, zip, copy, and move | Drag files, tap **Control** |
| Open the wheel for the Finder selection | **Control-Option-Space** |

Drop onto a slice to run it. Drop on the center, or press Escape, to cancel.

Email prepares a sendable copy and opens Mail with that file attached. It does not send the message.

## Optional tools

- **ffmpeg** (`brew install ffmpeg`) for video conversion and shrinking
- **LibreOffice** for Word and other Office files to PDF
- **cwebp** (`brew install webp`) for WebP export

## Build from source

```bash
./scripts/build-app.sh
open build/RadialDrop.app
```

To make a downloadable zip:

```bash
./scripts/package-app.sh
```
