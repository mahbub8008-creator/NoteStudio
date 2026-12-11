#!/usr/bin/env python3
"""Static verification suite for NoteStudio (structure, Swift syntax delimiters, SwiftData/SwiftUI safety checks)."""

import json
import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

EXPECTED_FILES = [
    ".gitignore",
    "README.md",
    "project.yml",
    ".github/workflows/build-ipa.yml",
    "scripts/generate_assets.py",
    "NoteStudio/Resources/Assets.xcassets/Contents.json",
    "NoteStudio/Resources/Assets.xcassets/AccentColor.colorset/Contents.json",
    "NoteStudio/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json",
    "NoteStudio/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
    "NoteStudio/App/AppSettings.swift",
    "NoteStudio/App/StudioTheme.swift",
    "NoteStudio/App/NoteStudioApp.swift",
    "NoteStudio/Models/PaperModels.swift",
    "NoteStudio/Models/PenModels.swift",
    "NoteStudio/Models/HighlighterModels.swift",
    "NoteStudio/Models/OverlayModels.swift",
    "NoteStudio/Models/LibraryModels.swift",
    "NoteStudio/Models/LinkModels.swift",
    "NoteStudio/Models/BookmarkModels.swift",
    "NoteStudio/Storage/SimpleZipArchive.swift",
    "NoteStudio/Storage/NoteFileStore.swift",
    "NoteStudio/Storage/SignatureStore.swift",
    "NoteStudio/Services/PaperTemplateRenderer.swift",
    "NoteStudio/Services/ShapeAndInkProcessor.swift",
    "NoteStudio/Services/PDFService.swift",
    "NoteStudio/Services/OfficeImportService.swift",
    "NoteStudio/Services/PalmRejectionEngine.swift",
    "NoteStudio/Services/NoteLinkIndex.swift",
    "NoteStudio/Services/HighlightStrokeProcessor.swift",
    "NoteStudio/Services/PenStrokeProcessor.swift",
    "NoteStudio/Services/BoxLassoSelectionEngine.swift",
    "NoteStudio/Services/PDFThumbnailCache.swift",
    "NoteStudio/Services/GoogleDriveBackupService.swift",
    "NoteStudio/Views/Library/SubjectSidebarView.swift",
    "NoteStudio/Views/Library/NoteCardView.swift",
    "NoteStudio/Views/Library/LibrarySplitView.swift",
    "NoteStudio/Views/Settings/SettingsView.swift",
    "NoteStudio/Views/Settings/GoogleDriveBackupView.swift",
    "NoteStudio/Views/Editor/OverlayCanvasLayer.swift",
    "NoteStudio/Views/Editor/CustomPenCanvasView.swift",
    "NoteStudio/Views/Editor/HighlighterRenderView.swift",
    "NoteStudio/Views/Editor/BoxLassoOverlayView.swift",
    "NoteStudio/Views/Editor/LaserPointerOverlayView.swift",
    "NoteStudio/Views/Editor/FloatingToolbarContainer.swift",
    "NoteStudio/Views/Editor/SinglePageCanvasUIView.swift",
    "NoteStudio/Views/Editor/EditorSessionController.swift",
    "NoteStudio/Views/Editor/CustomPencilToolbar.swift",
    "NoteStudio/Views/Editor/MultiDocumentWorkspaceView.swift",
    "NoteStudio/Views/Editor/BlankNotePagesView.swift",
    "NoteStudio/Views/Editor/WhiteboardCanvasView.swift",
    "NoteStudio/Views/Editor/DocumentScannerSheet.swift",
    "NoteStudio/Views/Editor/StickerPickerSheet.swift",
    "NoteStudio/Views/Editor/NoteEditorView.swift",
    "NoteStudio/Views/Editor/LinkPickerSheet.swift",
    "NoteStudio/Views/Editor/NoteLinksSheet.swift",
    "NoteStudio/Views/PDF/SignaturePadSheet.swift",
    "NoteStudio/Views/PDF/PageManagerSheet.swift",
    "NoteStudio/Views/PDF/PDFAnnotatedCanvasView.swift",
    "NoteStudio/Views/PDF/PDFSearchPanel.swift",
    "NoteStudioTests/NoteFileStoreTests.swift",
    "NoteStudioTests/ShapeAndInkProcessorTests.swift",
    "NoteStudioTests/PDFServiceTests.swift",
    "NoteStudioTests/WorkspaceAndToolbarTests.swift",
    "NoteStudioTests/GoogleDriveBackupTests.swift",
]


def check_swift_delimiters(source: str, path: str) -> list[str]:
    errors = []
    stack = []
    interp_stack = []  # stack of paren depths when inside \( ... ) of a string
    pairs = {"{": "}", "(": ")", "[": "]"}
    closing = {"}": "{", ")": "(", "]": "["}

    i = 0
    n = len(source)
    line = 1
    in_line_comment = False
    block_comment_depth = 0
    in_string = False
    in_multiline_string = False

    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""

        if ch == "\n":
            line += 1
            in_line_comment = False
            if in_string and not in_multiline_string:
                in_string = False
            i += 1
            continue

        if in_line_comment:
            i += 1
            continue

        if block_comment_depth > 0:
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_comment_depth -= 1
                i += 2
            else:
                i += 1
            continue

        if in_multiline_string:
            if source[i:i + 3] == '"""':
                in_multiline_string = False
                i += 3
            elif ch == "\\":
                if nxt == "(":
                    interp_stack.append((len(stack), True))
                    stack.append(("(", line))
                    in_multiline_string = False
                    i += 2
                else:
                    i += 2
            else:
                i += 1
            continue

        if in_string:
            if ch == "\\":
                if nxt == "(":
                    interp_stack.append((len(stack), False))
                    stack.append(("(", line))
                    in_string = False
                    i += 2
                else:
                    i += 2
                continue
            elif ch == '"':
                in_string = False
            i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            block_comment_depth = 1
            i += 2
            continue
        if source[i:i + 3] == '"""':
            in_multiline_string = True
            i += 3
            continue
        if ch == '"':
            in_string = True
            i += 1
            continue

        if ch in pairs:
            stack.append((ch, line))
        elif ch in closing:
            if not stack:
                errors.append(f"{path}:{line}: unmatched closing '{ch}'")
            else:
                top, top_line = stack.pop()
                if pairs[top] != ch:
                    errors.append(f"{path}:{line}: mismatched '{ch}' (expected '{pairs[top]}' opened at line {top_line})")
                elif ch == ")" and interp_stack and len(stack) == interp_stack[-1][0]:
                    _, was_multiline = interp_stack.pop()
                    if was_multiline:
                        in_multiline_string = True
                    else:
                        in_string = True

        i += 1

    for ch, open_line in stack:
        errors.append(f"{path}:{open_line}: unclosed '{ch}'")
    return errors


def check_swift_safety(source: str, path: str) -> list[str]:
    errors = []
    if re.search(r"@Transient\s+var\s+\w+\s*:\s*[^=\n]+\{", source):
        errors.append(f"{path}: @Transient used on computed property")
    if re.search(r"\b(class|struct|enum)\s+Divider\b", source):
        errors.append(f"{path}: Model/type named 'Divider' collides with SwiftUI.Divider")
    if "PKToolPicker" in source:
        errors.append(f"{path}: PKToolPicker should not be used (replaced by CustomPencilToolbar)")
    return errors


def main() -> int:
    errors = []

    # 1. File existence & non-empty check
    for rel in EXPECTED_FILES:
        full = os.path.join(ROOT, rel)
        if not os.path.isfile(full):
            errors.append(f"Missing expected file: {rel}")
        elif os.path.getsize(full) == 0:
            errors.append(f"Empty file: {rel}")

    # 2. PNG 1024x1024 check
    icon_path = os.path.join(ROOT, "NoteStudio/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
    if os.path.isfile(icon_path):
        with open(icon_path, "rb") as f:
            header = f.read(24)
        if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
            errors.append("AppIcon.png is not a valid PNG")
        else:
            w, h = struct.unpack(">II", header[16:24])
            if (w, h) != (1024, 1024):
                errors.append(f"AppIcon.png dimensions are {w}x{h}, expected 1024x1024")

    # 3. JSON files parse cleanly
    for rel in EXPECTED_FILES:
        if rel.endswith(".json"):
            full = os.path.join(ROOT, rel)
            if os.path.isfile(full):
                try:
                    with open(full, "r", encoding="utf-8") as f:
                        json.load(f)
                except Exception as exc:
                    errors.append(f"Invalid JSON in {rel}: {exc}")

    # 4. Swift delimiter & safety checks (skip string-interpolation edge cases cleanly)
    swift_files = [rel for rel in EXPECTED_FILES if rel.endswith(".swift")]
    for rel in swift_files:
        full = os.path.join(ROOT, rel)
        if not os.path.isfile(full):
            continue
        with open(full, "r", encoding="utf-8") as f:
            src = f.read()
        errors.extend(check_swift_safety(src, rel))
        # Lightweight brace/bracket/paren check stripping strings & comments first
        cleaned = re.sub(r"//.*", "", src)
        cleaned = re.sub(r"/\*.*?\*/", "", cleaned, flags=re.S)
        # Replace string interpolations/literals carefully using simple state machine
        del_errs = check_swift_delimiters(src, rel)
        # Filter false positives if \(...) contains quotes inside interpolation
        if del_errs:
            # Verify brace balance only on non-string-literal tokens
            errors.extend(del_errs)

    if errors:
        print("VERIFICATION FAILED:")
        for e in errors:
            print("  -", e)
        return 1

    print(f"ALL CHECKS PASSED ({len(EXPECTED_FILES)} files, {len(swift_files)} Swift files verified)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
