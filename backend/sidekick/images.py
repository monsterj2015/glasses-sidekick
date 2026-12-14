"""Image handling: normalise, strip metadata, downscale and encode for Claude."""

from __future__ import annotations

import base64
import io
from dataclasses import dataclass
from pathlib import Path

from PIL import Image, ImageOps

# Stored copies are capped so one photo can't take tens of megabytes.
STORE_MAX_PX = 2400


@dataclass(frozen=True)
class EncodedImage:
    media_type: str
    data: str  # base64, no newlines
    width: int
    height: int


def load_image(raw: bytes) -> Image.Image:
    """Decode bytes into an upright RGB image with no metadata attached.

    Re-encoding from pixels drops EXIF, including any GPS position the camera wrote.
    """
    img = Image.open(io.BytesIO(raw))
    img = ImageOps.exif_transpose(img)  # apply the rotation flag before it is dropped
    if img.mode != "RGB":
        img = img.convert("RGB")
    clean = Image.new("RGB", img.size)
    clean.paste(img)
    return clean


def downscale(img: Image.Image, long_edge: int) -> Image.Image:
    """Shrink so the longer side is at most `long_edge`. Never enlarges."""
    if max(img.size) <= long_edge:
        return img
    scale = long_edge / max(img.size)
    size = (max(1, round(img.width * scale)), max(1, round(img.height * scale)))
    return img.resize(size, Image.Resampling.LANCZOS)


def to_jpeg(img: Image.Image, quality: int = 88) -> bytes:
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=quality, optimize=True)
    return buf.getvalue()


def encode_for_claude(img: Image.Image, long_edge: int) -> EncodedImage:
    small = downscale(img, long_edge)
    data = base64.standard_b64encode(to_jpeg(small)).decode("ascii")
    return EncodedImage("image/jpeg", data, small.width, small.height)


def store_image(img: Image.Image, images_dir: Path, capture_id: str, when_iso: str) -> Path:
    """Save under images/YYYY/MM/ and return the path relative to the data dir."""
    year, month = when_iso[:4], when_iso[5:7]
    folder = images_dir / year / month
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{capture_id}.jpg"
    path.write_bytes(to_jpeg(downscale(img, STORE_MAX_PX)))
    return path.relative_to(images_dir.parent)
