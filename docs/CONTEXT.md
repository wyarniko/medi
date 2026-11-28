# Medi — domain vocabulary

Use these names in code, comments and reviews.

## Input

- **Trackpad**: one multitouch surface, built-in or Magic Trackpad. Known by its `TrackpadInfo` (id, name, size in mm). Not every multitouch device is a trackpad: the Magic Mouse and the Touch Bar are not.
- **Trackpad roster**: the set of trackpads currently started, and the rebuild rules (hot-plug, wake, health check, user rescan). `TrackpadRoster` in the app.
- **Frame**: one sample of every finger on one trackpad, in millimetres from the bottom-left corner (`TouchFrame`). Only **contacts** (make touch, touching) count; hover, break and linger do not.
- **Edge**: left, right, top, bottom strip of the surface, `edgeWidthMM` wide. **Corner**: a square where two edges meet. **Active area**: the part of a side edge, from the bottom, where a slide may start.

## Gestures (`EdgeGestureEngine`, pure)

- **Candidate**: a single finger that landed in an edge or tap zone and has not yet become anything. The pointer is frozen tentatively while it lasts.
- **Slide**: a candidate that moved along its edge; produces **steps** (one per `stepDistanceMM`, quarter steps when **fine**). Side edges slide vertically, the top edge sideways.
- **Swipe**: a slide along the bottom edge; one **skip track** per swipe.
- **Tap zone**: an active corner, or the bottom centre when bottom double-tap is on. Two quick taps in the same zone make a **double-tap**.

## Dispatch (`GestureDispatcher`, pure)

- **Plan**: the ordered list of **effects** one batch of gesture events calls for.
- **Effect**: one thing the app must do. **Urgent** effects (pointer hold, click suppression, haptics) run on the multitouch thread that produced them; the rest run on the main thread.
- **Pointer hold**: keeping the pointer where it was when the finger landed. Tentative until the candidate becomes a slide or swipe, committed after, released at the end. A candidate that ends in the same batch as a slide begins keeps its hold.
- **Click suppression**: swallowing the tap-to-click that a corner double-tap would otherwise produce.

## Edge controls

- **Edge control**: what a side or top edge adjusts: **Volume**, **Brightness**, **Key Light**. In the app each is one **level control** adapter with the same shape: begin slide, step, end slide, read level. Whether it shows a HUD, which route it takes and what it falls back to is the adapter's own business.
- **Brightness route**: keys for the built-in display, DisplayServices for Apple displays, DDC/CI for everything else. The display is chosen when the slide begins and kept until it ends.
- **HUD**: Medi's own small on-screen display, for things macOS has no display of its own for.

## Settings

- **Settings**: one value with everything the user can change; `GestureConfig` and `DispatchOptions` are derived from it. Stored as JSON; missing fields keep their defaults.
