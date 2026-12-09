#!/usr/bin/env python3
"""Generate a small GTK icon theme from Nerd Font glyphs.

Usage: luciole-icons.py <font-dir> <output-dir>

The font directory is searched for JetBrainsMonoNerdFont-Regular.ttf. Every
icon is one glyph rendered to a 16x16 SVG with the glyph's own outline, so the
result scales cleanly and can be recolored by the icon theme consumer.
"""

import os
import sys

from fontTools.misc.transform import Transform
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

FONT_NAME = "JetBrainsMonoNerdFont-Regular.ttf"

# Nerd Font codepoints (Material Design Icons / Font Awesome range).
DIR = 0xF07B
DIR_OPEN = 0xF07C
FILE = 0xF15B
FILE_TEXT = 0xF15C
HOME = 0xF015
IMAGE = 0xF1C5
VIDEO = 0xF1C8
AUDIO = 0xF1C7
ARCHIVE = 0xF1C6
PDF = 0xF1C1
EXEC = 0xF489
LINK = 0xF481
TRASH = 0xF1F8
DRIVE = 0xF0A0
NETWORK = 0xF0AC
DESKTOP = 0xF108
TERMINAL = 0xF120
FONT = 0xF031
DOWNLOAD = 0xF019
MUSIC = 0xF001
PICTURE = 0xF03E
VIDEO_CAMERA = 0xF03D
PHONE = 0xF10B
USERS = 0xF0C0

ICONS = {
    "places": {
        "folder": DIR,
        "folder-open": DIR_OPEN,
        "inode-directory": DIR,
        "user-home": HOME,
        "user-desktop": DESKTOP,
        "folder-documents": FILE_TEXT,
        "folder-download": DOWNLOAD,
        "folder-music": MUSIC,
        "folder-pictures": PICTURE,
        "folder-videos": VIDEO_CAMERA,
        "folder-publicshare": USERS,
        "folder-templates": FILE_TEXT,
        "user-trash": TRASH,
        "user-trash-full": TRASH,
        "network-workgroup": NETWORK,
        "network-server": NETWORK,
        "drive-harddisk": DRIVE,
        "drive-harddisk-solidstate": DRIVE,
        "drive-removable-media": DRIVE,
        "media-optical": DRIVE,
        "computer": DESKTOP,
        "filesystem": DRIVE,
    },
    "mimetypes": {
        "text-x-generic": FILE_TEXT,
        "text-plain": FILE_TEXT,
        "text-markdown": FILE_TEXT,
        "text-html": FILE_TEXT,
        "application-pdf": PDF,
        "application-x-executable": EXEC,
        "image-x-generic": IMAGE,
        "video-x-generic": VIDEO,
        "audio-x-generic": AUDIO,
        "package-x-generic": ARCHIVE,
        "application-x-archive": ARCHIVE,
        "application-zip": ARCHIVE,
        "application-x-tar": ARCHIVE,
        "application-x-compressed-tar": ARCHIVE,
        "application-json": FILE_TEXT,
        "application-xml": FILE_TEXT,
        "application-x-shellscript": EXEC,
        "font-x-generic": FONT,
        "x-office-document": FILE_TEXT,
        "x-office-spreadsheet": FILE_TEXT,
        "x-office-presentation": FILE_TEXT,
    },
    "devices": {
        "drive-harddisk": DRIVE,
        "drive-removable-media": DRIVE,
        "media-optical": DRIVE,
        "network-server": NETWORK,
        "phone": PHONE,
    },
    "status": {
        "emblem-symbolic-link": LINK,
        "inode-symlink": LINK,
    },
    "apps": {
        "system-file-manager": DIR,
        "utilities-terminal": TERMINAL,
    },
}


def find_font(font_dir):
    for root, _dirs, files in os.walk(font_dir, followlinks=True):
        if FONT_NAME in files:
            return os.path.join(root, FONT_NAME)
    raise SystemExit(f"{FONT_NAME} not found under {font_dir}")


def glyph_svg(glyphset, cmap, codepoint, fallback):
    glyph_name = cmap.get(codepoint) or cmap.get(fallback)
    if glyph_name is None:
        return None
    glyph = glyphset[glyph_name]

    bounds = BoundsPen(glyphset)
    glyph.draw(bounds)
    if bounds.bounds is None:
        return None
    x0, y0, x1, y1 = bounds.bounds
    width = max(x1 - x0, 1)
    height = max(y1 - y0, 1)

    pad = 1.5
    scale = (16 - 2 * pad) / max(width, height)
    tx = pad - scale * x0
    ty = pad + scale * y1

    path_pen = SVGPathPen(glyphset)
    glyph.draw(TransformPen(path_pen, Transform(scale, 0, 0, -scale, tx, ty)))
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" '
        'viewBox="0 0 16 16"><path fill="#ffffff" '
        f'd="{path_pen.getCommands()}"/></svg>\n'
    )


def main():
    font_dir, out_dir = sys.argv[1], sys.argv[2]
    font = TTFont(find_font(font_dir))
    cmap = font.getBestCmap()
    glyphset = font.getGlyphSet()

    groups = sorted(ICONS)
    index = [
        "[Icon Theme]",
        "Name=Glyph-Dark",
        "Comment=Nerd Font glyph icons generated from JetBrainsMono Nerd Font",
        "Inherits=Papirus-Dark,hicolor",
        "FollowsColorScheme=true",
        "Directories=" + ",".join(f"scalable/{group}" for group in groups),
        "",
    ]
    for group in groups:
        index += [
            f"[scalable/{group}]",
            "Size=16",
            "Type=Scalable",
            "MinSize=8",
            "MaxSize=512",
            "",
        ]

    os.makedirs(os.path.join(out_dir, "share", "icons", "Glyph-Dark"), exist_ok=True)
    theme_dir = os.path.join(out_dir, "share", "icons", "Glyph-Dark")
    with open(os.path.join(theme_dir, "index.theme"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(index))

    for group, icons in ICONS.items():
        group_dir = os.path.join(theme_dir, "scalable", group)
        os.makedirs(group_dir, exist_ok=True)
        for name, codepoint in icons.items():
            svg = glyph_svg(glyphset, cmap, codepoint, DIR)
            if svg is None:
                continue
            with open(os.path.join(group_dir, f"{name}.svg"), "w", encoding="utf-8") as handle:
                handle.write(svg)


if __name__ == "__main__":
    main()
