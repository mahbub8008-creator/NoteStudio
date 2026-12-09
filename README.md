# NoteStudio (iPadOS)

A native SwiftUI + UIKit note-taking, PDF annotation, whiteboard, and document-markup app built for iPadOS 17+ and Apple Pencil.

## Implemented Features (Milestones 1–3)

### 1. Writing, Drawing & Ink Tools
- **Custom PencilKit Toolbar:** Replaces Apple's floating `PKToolPicker` with a compact, collapsible custom bar featuring Pen styles (Ballpoint, Monoline, Fountain, Pencil), Highlighter, Eraser, Lasso, Text, Study Tape, Form/Hand mode, Ruler, quick favorite colors, and thickness presets.
- **Auto-Return Eraser:** Finishing an erase stroke automatically switches back to your previous Pen, Highlighter, or Lasso tool (configurable in Eraser popover and Settings).
- **Shape Recognition:** Hold briefly at the end of a stroke (or tap Snap Shape) to convert lines, circles, ellipses, triangles, and rectangles into clean vector strokes.
- **Ink Stabilization & Line Styles:** Configurable stroke smoothing plus solid, dashed, and dotted stroke modes.
- **Apple Pencil Interactions:** Double-tap toggle (ink ↔ eraser) and live hover preview ring.
- **Paper Templates & Themes:** Blank, Ruled (Narrow/Wide), Grid (Small/Medium), Dotted, Cornell, and Planner in White, Cream, Dark, and Pure Black themes.
- **Tape Tool (Active Recall):** Draw opaque tape strips over definitions/answers and tap to reveal or hide while studying.
- **Infinite Whiteboard Mode:** Boundless zoomable canvas (`0.25x–4.0x`) that automatically expands as you draw near any edge.

### 2. Multi-PDF Tabs & Side-by-Side Split View
- **Open Multiple PDFs & Notes at Once:** Import multiple PDFs simultaneously or add open documents to a live tab bar.
- **Side-by-Side Split View:** View and annotate two PDFs or notes simultaneously with a draggable split divider, pane focus switching, and swap panes.

### 2. Text, Media & Overlays
- **Typed Text Boxes:** Movable/resizable rich-text boxes with font styles, colors, bullet lists, and interactive checklists.
- **Photos, Document Scanner, Sticky Notes & Stickers:** Photo Library picker, camera Document Scanner (`VNDocumentCameraViewController`), colored lined/unlined sticky notes, and built-in + custom stickers.

### 3. PDFs, Forms & Office Import
- **PDF Import & Markup:** Smooth multi-page PDF annotation using `PDFView` + `PDFPageOverlayViewProvider` + `PencilKit`.
- **Page Management:** Thumbnail grid to jump, insert blank/template pages, duplicate, rotate (`90°` CW/CCW), reorder, and delete pages.
- **Form Filling & Signatures:** Switch to Form/Read mode to fill interactive PDF widgets, plus draw and save reusable signatures.
- **Flattened PDF Export:** Composite templates/PDFs, ink, text boxes, checklists, sticky notes, images, signatures, stickers, and tape into a standard shareable PDF.
- **Office Document Import:** Offline `.docx`, `.pptx`, `.xlsx`, `.rtf`, `.html`, and `.txt` conversion to annotatable PDFs via `WKWebView.createPDF`.

### 4. Page & Note Links
- **Link a Selection:** Select ink with the Lasso tool and tap the link button, or select a text box and tap its link button. Choose a note and a page.
- **Link Badges:** Linked areas show a small link badge on the page. Tap the badge in Text, Tape, or Form / Read mode to open the linked page.
- **Backlinks Panel:** The link button in the top-right panel lists the links from the current note, and the backlinks other notes make to it.
- **Safe Cleanup:** Deleting a page or a note also removes the links that point to it. Links are saved with the note, the `.notestudio` package, and the library backup.

### 7 & 8. Organization & Local Backup
- **Library Hierarchy:** Dividers, color/icon Subjects, Tags, Favorites, Recents, and Trash.
- **Local Backup & Files Integration:** Full library `.zip` export/restore, `.notestudio` package export/import, and iPad Files app access (`UIFileSharingEnabled`).

---

## Building the `.ipa` on GitHub Actions (from Windows)

1. Create a new repository on GitHub.
2. Push this `NoteStudio` folder to `main`:
   ```bash
   cd NoteStudio
   git remote add origin https://github.com/<your-user>/<your-repo>.git
   git push -u origin main
   ```
3. Open the **Actions** tab on GitHub and wait for **Build and Test NoteStudio IPA** to finish (~3 minutes).
4. Download the **NoteStudio-iPadOS-IPA** artifact and unzip `NoteStudio.ipa`.
5. Sideload `NoteStudio.ipa` onto your iPad using **SideStore** (recommended), **AltStore**, or **Sideloadly**.
