# Film Computer for iPad

A native SwiftUI design study of the Visual Scale editor. The photograph, the five linked crops and the Lab Tech arithmetic stay visible together. The iPad target lives here independently of the Mac editor.

## Open the study

If the local project has already been generated, open `FilmComputerPad.xcodeproj`, choose an iPad simulator and run the FilmComputerPad scheme. For a fresh checkout use Xcode, XcodeGen and the [Mac lab environment](../../README.md#installation-boundary). From the repository root, set `FC_LAB` to the absolute path of the existing `.pocketlab-local` directory if this checkout is in a worktree.

```bash
bash native/iPad/prepare.sh
open native/iPad/FilmComputerPad.xcodeproj
```

The default roll uses the [lamplit portrait by DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178) under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). To try a different roll, pass one or more photo paths to `prepare.sh`. For example, to recreate the local design review with the two synthetic studies present, use the command below.

```bash
bash native/iPad/prepare.sh .work/ipad/Breakwater.png .work/ipad/Headland.png
```

Preparation replaces the generated roll in `.work/ipad/Proofs`. It puts the selected working prints and their names into the local app bundle. Simulator tests also capture screens in Xcode's test results. Use public or synthetic frames for a review you intend to share.

## Working with touch

- **Develop** keeps the complete photograph in view. Place the white corners by tapping or dragging. They select the same area in all five crops without changing metering or framing.
- **Visual Scale** lets you press and sweep across the crops. Lift on a crop to accept its offset or slide outside to cancel. The ruler is continuous. A gesture adds at most one undo step. Tap the selected parameter again for numeric entry and hundredth steps.
- **Inspection** supports pinch, double-tap and panning. Fit restores the whole frame. 1:1 uses the pixels of the working proof. The expand icon hides the controls and selection marks.
- **Film stock** opens a contact sheet made from this photograph. Switching stock retains offsets. Paper is available for negatives.
- **Lab Tech** shows the selected control's manual offset, recommendation and total. Tap its name or readings for the whole table. Locking a total transfers it into the manual setting and excludes the recommendation for that axis.
- **Compare** uses a draggable divider. Film compares the neutral baseline with the working print. Lab Tech compares the same film and offsets with assistance off and on. These comparisons leave the edit alone.
- **Test strips** presents three full frames with a choice of exposure intervals. Tap a frame to return to Develop. Each photograph in the roll has independent editing history for this session.

## Layout

The wide layout places film and Lab Tech within thumb reach on either side of the scale. Portrait and narrower windows put them below the five previews. When enough space remains beside or below the fitted picture, a second view magnifies the selected detail. The fingertip can move the selection on the overview while the detail stays clear. The detail view can be hidden, and it yields to manual zoom.

The orange marker identifies the current value. Weight, position, labels, the diamond and checkmarks carry selection as well. Controls use the system typeface with tabular numbers. Avoid overlaying controls on the picture while judging a print.

## Scope and verification

The [preparation step](prepare.py) runs the existing Mac renderer for seven stocks with Lab Tech on and off. It records the corresponding recommendations. The iPad displays those local JPEG proofs at up to 1700 pixels on the long edge. A display matrix approximates manual changes and locked offsets for immediate interaction. Lab Tech does not re-meter on the device. Share exports the current working preview. Native RAW development, persistent recipes and full-resolution export remain in the Mac workflow.

Run **Product → Test** in the generated project. [PadChecks](Tests/PadChecks.swift) covers the prepared roll, bounds, undo, stock changes and layout captures. [PadGestures](UITests/PadGestures.swift) exercises touch and rotation in Simulator.
