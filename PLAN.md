# PhotoMate for macOS - Plan

## 1. Scope

### Version 1 requirements
- Crop, rotate and color correct an image
- Import from Finder only
- Rotate in 90 degree steps, plus a slider that moves 1 degree at a time
- Simple UI with all tools readily available
- Undo/redo
- Input formats: JPEG, PNG, HEIC, TIFF. No RAW support
- Save as PNG or JPG
- User photos and intermediate copies are never saved anywhere. The only file written is the edited image, to the location the user selects
- macOS 26 or later
- For personal use

### Version 2
- Background removal (section 8)

### Added later
- Built-in filters (B&W, film looks and others) and grain with an intensity slider

### Not in scope
Anything not listed above: layers, brushes, text, batch editing, a photo library, cloud features.

Items marked **(proposed)** below are my suggestions, not stated requirements.

## 2. Technology

| Area | Choice | Reason |
|---|---|---|
| Language | Swift | Native |
| UI | SwiftUI, with an AppKit/Metal view for the canvas | SwiftUI for controls, finer control over drawing and mouse handling on the canvas |
| Image processing | Core Image on Metal | GPU accelerated, built-in color adjustments |
| File read/write | Image I/O | Handles orientation, color profiles, PNG and JPG |
| Minimum OS | macOS 26 | Required |
| Distribution | Personal use: built and run locally from Xcode, no App Store or notarization | Required: personal use |
| Sandbox | App Sandbox, user-selected file access only **(proposed)** | Least privilege |

No third-party dependencies.

## 3. User experience

### Layout
A single window. No tool is hidden in a menu or behind a mode switcher.

```
+--------------------------------------------------------------+
| [Open]   [Undo] [Redo]          [- Zoom +] [Fit]    [Export] |
+---------------------------------------------+----------------+
|                                             | CROP           |
|                                             |  Aspect: Free  |
|                                             |  [Crop]        |
|                                             |----------------|
|                                             | ROTATE         |
|              Image canvas                   |  [90 L] [90 R] |
|                                             |  Angle      -o-|
|                                             |----------------|
|      (empty state: "Drop an image here      | COLOR          |
|       or click Open")                       |  Exposure   -o-|
|                                             |  Contrast   -o-|
|                                             |  Highlights -o-|
|                                             |  Shadows    -o-|
|                                             |  Saturation -o-|
|                                             |  Temperature-o-|
|                                             |  Tint       -o-|
|                                             |  [Reset color] |
|                                             |----------------|
|                                             | BACKGROUND     |
|                                             |  [Remove]      |
+---------------------------------------------+----------------+
```

The inspector must fit without scrolling at the minimum window size, so that every tool stays visible.

### Import
- **Open** button and Cmd+O, using the standard Finder file dialog
- Drag a file from Finder onto the window **(proposed)**
- "Open With" from Finder **(proposed)**
- No Photos library, camera, clipboard or URL import
- Formats: JPEG, PNG, HEIC, TIFF. RAW files are rejected with a clear message
- One image at a time **(proposed)**

### Tools
- **Crop:** draggable handles over the image, area outside dimmed. Aspect presets: Free, Original, 1:1, 4:3, 16:9 **(proposed)**. 4:3 and 16:9 follow the image orientation. Return applies, Esc cancels. Re-entering crop shows the full image, so a crop can be widened again.
- **Rotate:** 90 degrees left and right, plus an angle slider in 1 degree steps. Slider range -45 to +45 degrees, which with the 90 degree buttons covers any angle **(proposed)**. The image is trimmed automatically so no empty corners show **(proposed)**.
- **Color:** the sliders shown above, with live preview. Double-click a slider to reset it.

### Filters and grain
A strip below the image, so that every tool stays visible.

- **Filters:** Original, B&W, Noir, Sepia, Warm Film, Cool Film, Faded, Vivid. One at a time, applied after the color sliders
- **Grain:** intensity slider from 0 to 100. Applied last, sized relative to the photo so the preview matches the export
- Choosing a filter is one undo step, as is one drag of the grain slider

### Shortcuts
| Action | Shortcut |
|---|---|
| Open | Cmd+O |
| Undo / Redo | Cmd+Z / Shift+Cmd+Z |
| Export | Cmd+S |
| Crop | C |
| Zoom in / out / fit | Cmd+= / Cmd+- / Cmd+0 |

### Protecting work
- The original file is never modified
- Warn before closing, quitting or opening another image with unexported edits **(proposed)**. Nothing is autosaved, so unexported edits are lost

## 4. Architecture

### Non-destructive editing
The source image is never changed. All edits are a small value type:

```swift
struct EditState: Equatable {
    var quarterTurns: Int          // 0...3
    var angleDegrees: Int          // slider, 1 degree steps
    var cropRect: CGRect           // normalized 0...1
    var color: ColorAdjustments    // one value per slider
    var backgroundRemoved: Bool    // version 2
    var filter: PhotoFilter        // one built-in look
    var grain: Int                 // 0...100
}
```

The displayed image is always `render(source, state, mask)`. This makes undo/redo simple and reliable, and avoids quality loss from repeated processing.

### Render pipeline
1. Load the source and apply EXIF orientation
2. Background mask, if removal is on (version 2), then color adjustments: `CIExposureAdjust`, a custom kernel for highlights, shadows, contrast and saturation, then `CITemperatureAndTint`. The kernel exists because `CIToneCurve` clips wide-gamut colors to sRGB
3. Rotate (90 degree steps and slider angle)
4. Crop

The preview renders a screen-sized copy for responsive sliders. Export renders at full resolution through the same pipeline.

### Components
| Component | Responsibility |
|---|---|
| `ImageLoader` | Open, validate, orientation, color profile |
| `EditState` | The edit values |
| `EditorModel` | Current state, undo/redo, unsaved status |
| `RenderPipeline` | Builds the Core Image chain |
| `BackgroundRemover` | Runs Vision off the main thread and builds the mask (version 2) |
| `CanvasView` | Display, zoom, pan, crop overlay |
| `InspectorView` | Tool controls |
| `Exporter` | PNG and JPG writing |

### Undo/redo
- Each committed action stores an `EditState` snapshot, registered with `UndoManager`. The Edit menu calls it directly, and defers to a text field when one is being edited
- One slider drag is one undo step, committed on mouse release
- Applying a crop is one step. Handle drags before Apply are not recorded
- A new edit after undo clears the redo history
- Opening another image clears the history
- Snapshots are tiny, so no history limit is needed. They hold settings only, never pixels, and stay in memory

### No saved copies
Photos, previews, thumbnails and edit history are held in memory only.

- No autosave, drafts, crash recovery, disk caches or temporary files
- No window or session restoration of image content
- Nothing is copied to the clipboard
- Drag and drop reads the original file from its Finder location, without making a temporary copy
- No image data in logs
- Export encodes the image in memory, then writes directly to the chosen file. Atomic writing is not used, because it creates a temporary copy first. The trade-off: if a save fails partway, the chosen file can be left incomplete, so the app reports the error and keeps the edits open for another try
- The source file cannot be chosen as the export destination, so a failed save cannot damage the original

This covers what the app writes. macOS can still move app memory to disk (swap or sleep image), which the app does not control.


## 5. Export
- Standard save dialog with a format choice: PNG or JPG
- PNG is the default format
- PNG keeps any transparency in the source image. JPG fills transparent areas with white **(proposed)**
- JPG quality slider **(proposed)**
- Preserve the source color profile, such as Display P3 **(proposed)**
- The save dialog has a "Keep EXIF metadata" checkbox, off by default. When off, no camera or capture details are written
- Location data is always removed. Maker notes and free-text fields are also left out, since they could hold a place

## 6. Milestones (version 1)

| # | Deliverable | Done when |
|---|---|---|
| 1 | App shell and import | Images open from Finder, display correctly oriented, zoom and pan work |
| 2 | Edit model and undo/redo | `EditState`, pipeline and history in place, covered by unit tests |
| 3 | Rotate and crop | 90 degree steps, 1 degree slider and crop work in any order, with undo/redo |
| 4 | Color correction | Live sliders, one undo step per drag |
| 5 | Export | PNG and JPG match the preview, and no other files are written |
| 6 | Polish | Errors, empty state, accessibility, light and dark mode, app icon |

Undo/redo comes before the tools so that every tool is built on it.

**Status:** milestones 1 to 6 are built. Still to check by hand: mouse use of sliders and crop handles, drag and drop, the open and save dialogs, the unsaved edits warning, large images, and the file activity check in section 7.

## 7. Testing
- **Unit:** undo/redo sequences, crop and rotation coordinate math, export settings
- **Image comparison:** known input and `EditState` compared to a reference output
- **Manual:** large images (50 MP or more), all EXIF orientations, wide-gamut photos, corrupt or unsupported files
- **No saved copies:** monitor file system activity (`fs_usage`) through open, drag, edit, export, quit and a forced quit, and check the app's sandbox container afterwards. No image data should appear outside the chosen export file
- **Performance targets (proposed):** slider preview feels immediate (about 30 fps or better)

## 8. Version 2: background removal

### Requirements
- Remove the background only. Anything a person is holding should ideally be kept
- Removed areas are transparent: default to PNG, fill with white if saved as JPG
- The "no saved copies" rule applies, including to masks

### Approach
Person segmentation alone tends to drop held objects, so combine two on-device Vision results:

1. `VNGeneratePersonSegmentationRequest` at the `.accurate` quality level finds the people
2. `VNGenerateForegroundInstanceMaskRequest` separates the prominent subjects. A held object is often grouped with the person holding it
3. Keep the foreground instances that overlap a person (at least 10% of the instance is a person), and add the person mask to them
4. Discard all other instances, such as a pet or object standing apart from the people

- Upscale the person mask with `CIEdgePreserveUpsampleFilter` before combining
- Run on the unedited source, so the mask stays aligned through rotate and crop
- Keep the mask in memory only

**Status:** built. Tested with synthetic images only. Quality on real photos, including held objects, is still to be checked.

### Changes to the app
- Export is unavailable while removal is processing
- A Background section in the inspector, with remove and restore and a progress indicator. Removed areas show as a checkerboard
- `backgroundRemoved` added to `EditState`, each change being one undo step
- A mask step in the render pipeline, before color adjustments
- A `BackgroundRemover` component running off the main thread

### Edge cases
| Case | Behaviour |
|---|---|
| No person found (under 0.1% of the image) | Leave the image unchanged and say no person was detected |
| Processing fails | Show an error, leave the image unchanged |
| Image changed while processing | Discard the stale result |

### Known risks
- Fine hair, motion blur and low contrast may give rough edges
- A held object may still be missed, especially if large or extending far from the body
- Something touching a person, such as a chair or a pet beside them, may be kept
- Statues, mannequins or pictures of people may be detected as people

If quality is not good enough, the fallback is a bundled Core ML model, which adds app size and model licensing to check.
