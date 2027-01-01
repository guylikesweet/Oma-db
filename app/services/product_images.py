"""Server-side product thumbnail generation for efficient mobile downloads."""

from io import BytesIO

from PIL import Image, ImageOps


def make_product_thumbnail(raw: bytes, *, max_dimension: int = 768, quality: int = 88) -> bytes:
    """Return a crisp, compressed JPEG thumbnail with EXIF orientation applied."""
    if not raw:
        raise ValueError("Product image is empty.")
    with Image.open(BytesIO(raw)) as source:
        image = ImageOps.exif_transpose(source)
        image.thumbnail(
            (max_dimension, max_dimension),
            Image.Resampling.LANCZOS,
        )
        if "A" in image.getbands() or "transparency" in image.info:
            rgba = image.convert("RGBA")
            flattened = Image.new("RGB", rgba.size, (255, 255, 255))
            flattened.paste(rgba, mask=rgba.getchannel("A"))
        else:
            flattened = image.convert("RGB")

        output = BytesIO()
        flattened.save(
            output,
            format="JPEG",
            quality=quality,
            optimize=True,
            progressive=True,
        )
        return output.getvalue()
