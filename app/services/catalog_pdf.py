"""Premium editorial OmaBuy wholesale catalogue PDF renderer."""
import io
from datetime import datetime
from decimal import Decimal
from xml.sax.saxutils import escape

from PIL import Image, ImageOps, UnidentifiedImageError
from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.utils import ImageReader
from reportlab.platypus import Flowable, PageBreak, Paragraph, SimpleDocTemplate

NAVY = colors.HexColor("#102B4E")
NAVY_DARK = colors.HexColor("#0A203B")
ORANGE = colors.HexColor("#D66B43")
CREAM = colors.HexColor("#F7F4EE")
PAPER = colors.HexColor("#FFFEFC")
INK = colors.HexColor("#172332")
MUTED = colors.HexColor("#69737C")
LINE = colors.HexColor("#DEDCD5")
PALE = colors.HexColor("#F0EEE8")
WHITE = colors.white
PAGE_W, PAGE_H = A4


def _money(value):
    try:
        return f"NGN {Decimal(str(value)):,.2f}"
    except Exception:
        return f"NGN {value}"


def _date(value):
    return value.strftime("%d %B %Y") if value else "Not dated"


def _logo(settings):
    if getattr(settings, "logo_data", None):
        return settings.logo_data
    try:
        from app.services.labels import get_logo_bytes
        return get_logo_bytes()[0]
    except Exception:
        return None


def _photo_bytes(image_row, size=(1200, 1200)):
    try:
        with Image.open(io.BytesIO(image_row.image_data)) as source:
            image = ImageOps.exif_transpose(source).convert("RGB")
            image.thumbnail(size, Image.Resampling.LANCZOS)
            output = io.BytesIO()
            image.save(output, "JPEG", quality=86, optimize=True)
            return output.getvalue()
    except (UnidentifiedImageError, OSError, ValueError):
        return None


def _item_photos(item, limit=4):
    images = sorted(item.images, key=lambda row: (not row.is_thumbnail, row.sort_order, row.id))
    result = []
    for row in images[:limit]:
        data = _photo_bytes(row)
        if data:
            result.append(data)
    return result


def _draw_image_contain(canvas, data, x, y, width, height, inset=0):
    if not data:
        return False
    try:
        reader = ImageReader(io.BytesIO(data))
        iw, ih = reader.getSize()
        scale = min((width - inset * 2) / iw, (height - inset * 2) / ih)
        dw, dh = iw * scale, ih * scale
        canvas.drawImage(reader, x + (width - dw) / 2, y + (height - dh) / 2,
                         width=dw, height=dh, preserveAspectRatio=True, mask="auto")
        return True
    except Exception:
        return False


def _draw_image_cover(canvas, data, x, y, width, height):
    """Fill the image frame edge-to-edge by cropping, never stretching."""
    if not data:
        return False
    try:
        with Image.open(io.BytesIO(data)) as source:
            image = ImageOps.exif_transpose(source).convert("RGB")
            target_ratio = width / height
            source_ratio = image.width / image.height
            if source_ratio > target_ratio:
                crop_width = max(1, round(image.height * target_ratio))
                left = (image.width - crop_width) // 2
                image = image.crop((left, 0, left + crop_width, image.height))
            elif source_ratio < target_ratio:
                crop_height = max(1, round(image.width / target_ratio))
                top = (image.height - crop_height) // 2
                image = image.crop((0, top, image.width, top + crop_height))
            image = image.resize((max(1, round(width * 2)), max(1, round(height * 2))),
                                 Image.Resampling.LANCZOS)
            canvas.drawImage(ImageReader(image), x, y, width=width, height=height,
                             preserveAspectRatio=False, mask="auto")
        return True
    except Exception:
        return False


class EditorialCover(Flowable):
    def __init__(self, width, height, catalog, settings, valid_as_of, logo, items):
        super().__init__()
        self.width, self.height = width, height
        self.catalog, self.settings = catalog, settings
        self.valid_as_of, self.logo = valid_as_of, logo
        self.items = items

    def wrap(self, availWidth, availHeight):
        return self.width, self.height

    def draw(self):
        c, w, h = self.canv, self.width, self.height
        c.saveState()
        c.setFillColor(CREAM)
        c.rect(0, 0, w, h, fill=1, stroke=0)

        # Quiet architectural lines and layered brand shapes.
        c.setStrokeColor(colors.HexColor("#E8E1D6"))
        c.setLineWidth(0.7)
        for i in range(7):
            c.arc(w * 0.36 + i * 13, h * 0.62 + i * 8,
                  w * 1.02 + i * 15, h * 1.18 + i * 15, 105, 80)
        c.setFillColor(ORANGE)
        c.circle(w + 28, h * 0.64, 150, fill=1, stroke=0)
        c.setFillColor(NAVY)
        c.wedge(w * 0.58, -70, w * 1.3, h * 0.37, 5, 175, fill=1, stroke=0)
        c.setFillColor(colors.HexColor("#E9E5DB"))
        c.wedge(w * 0.43, -85, w * 1.05, h * 0.40, 5, 175, fill=1, stroke=0)

        # Brand masthead.
        if self.logo:
            _draw_image_contain(c, self.logo, 25, h - 94, 135, 62, 2)
        else:
            c.setFillColor(NAVY)
            c.setFont("Helvetica-Bold", 23)
            c.drawString(28, h - 58, "OMA")
            c.setFont("Helvetica", 7)
            c.drawString(30, h - 72, "BUY  |  WHOLESALE")
        c.setFillColor(NAVY)
        c.setFont("Helvetica-Bold", 7.5)
        c.drawRightString(w - 25, h - 43, "WHOLESALE PRODUCT CATALOGUE")
        c.setFillColor(MUTED)
        c.setFont("Helvetica", 7)
        c.drawRightString(w - 25, h - 57, f"EDITION  {self.valid_as_of.strftime('%Y').upper()}  /  {len(self.items)} PRODUCTS")
        c.setStrokeColor(LINE)
        c.line(25, h - 105, w - 25, h - 105)

        # Main editorial headline.
        left = 28
        top = h - 158
        c.setFillColor(ORANGE)
        c.setFont("Helvetica-Bold", 9)
        c.drawString(left, top, "DISCOVER THE OMA COLLECTION")
        c.setFillColor(NAVY_DARK)
        c.setFont("Times-Italic", 36)
        c.drawString(left, top - 54, "Trade with")
        c.setFont("Times-Bold", 42)
        c.drawString(left, top - 99, "confidence.")
        c.setFillColor(ORANGE)
        c.roundRect(left, top - 119, 190, 4, 2, fill=1, stroke=0)

        tagline = (self.catalog.tagline or "Making trading and financing easier.").strip()
        tagline_style = ParagraphStyle(
            "coverTagline", fontName="Helvetica-Bold", fontSize=11.5, leading=16,
            textColor=NAVY, alignment=TA_LEFT,
        )
        p = Paragraph(escape(tagline), tagline_style)
        _, ph = p.wrap(w * 0.48, 65)
        p.drawOn(c, left, top - 145 - ph)

        about = (self.catalog.about_text or
                 "Explore a considered range of products selected to support retailers, entrepreneurs and growing businesses.").strip()
        if len(about) > 330:
            about = about[:327].rsplit(" ", 1)[0] + "..."
        body_style = ParagraphStyle(
            "coverBody", fontName="Helvetica", fontSize=8.7, leading=13,
            textColor=MUTED,
        )
        body = Paragraph(escape(about), body_style)
        _, bh = body.wrap(w * 0.47, 105)
        body_y = top - 165 - ph - bh
        body.drawOn(c, left, body_y)

        # Product photography collage, sourced only from catalog images.
        photos = []
        for item in self.items:
            photos.extend(_item_photos(item, 1))
            if len(photos) >= 3:
                break
        hero_x, hero_y = w * 0.52, h * 0.24
        hero_w, hero_h = w * 0.46, h * 0.43
        # Edge-to-edge photography: no white mat, visible frame, or inset.
        if photos:
            _draw_image_cover(c, photos[0], hero_x, hero_y, hero_w, hero_h)
        else:
            c.setFillColor(PALE)
            c.rect(hero_x, hero_y, hero_w, hero_h, fill=1, stroke=0)
            c.setFillColor(MUTED)
            c.setFont("Helvetica", 9)
            c.drawCentredString(hero_x + hero_w / 2, hero_y + hero_h / 2, "YOUR PRODUCT COLLECTION")
        # Supporting image tiles.
        tile_w, tile_h = 76, 76
        for index, photo in enumerate(photos[1:3]):
            tx = hero_x + 14 + index * (tile_w + 10)
            ty = hero_y + 14
            _draw_image_cover(c, photo, tx, ty, tile_w, tile_h)

        # Clear buyer value proposition; avoid unsupported delivery/discount promises.
        feature_y = h * 0.205
        features = [
            ("01", "PRODUCT DETAILS", "Clear specifications"),
            ("02", "WHOLESALE PRICING", "Price per unit"),
            ("03", "ORDER GUIDANCE", "Minimum order quantity"),
        ]
        for index, (num, heading, sub) in enumerate(features):
            fx = 29 + index * (w - 58) / 3
            c.setFillColor(ORANGE)
            c.setFont("Helvetica-Bold", 8)
            c.drawString(fx, feature_y + 18, num)
            c.setFillColor(NAVY)
            c.setFont("Helvetica-Bold", 7.1)
            c.drawString(fx + 23, feature_y + 18, heading)
            c.setFillColor(MUTED)
            c.setFont("Helvetica", 7.1)
            c.drawString(fx + 23, feature_y + 5, sub)

        # Navy closing band.
        band_h = 82
        c.setFillColor(NAVY_DARK)
        c.rect(0, 0, w, band_h, fill=1, stroke=0)
        c.setFillColor(WHITE)
        c.setFont("Times-Italic", 19)
        c.drawString(28, 51, "Source thoughtfully. Grow confidently.")
        c.setFillColor(colors.HexColor("#D8E0E8"))
        c.setFont("Helvetica", 8)
        c.drawString(29, 31, "A wholesale collection from OmaBuy.")
        c.setFillColor(colors.HexColor("#E9B39E"))
        c.setFont("Helvetica-Bold", 7)
        c.drawRightString(w - 28, 31, f"CATALOGUE UPDATED  {_date(self.valid_as_of).upper()}")
        c.restoreState()


class ProductGridPage(Flowable):
    """A two-column, three-row editorial product spread."""
    def __init__(self, items, width, height, start_number):
        super().__init__()
        self.items, self.width, self.height = items, width, height
        self.start_number = start_number
        self.photos = [_item_photos(item, 4) for item in items]

    def wrap(self, availWidth, availHeight):
        return self.width, self.height

    def _card(self, c, item, photos, x, y, cw, ch, number):
        c.setFillColor(PAPER)
        c.setStrokeColor(LINE)
        c.setLineWidth(0.65)
        c.roundRect(x, y, cw, ch, 10, fill=1, stroke=1)

        image_x, image_y = x + 8, y + ch * 0.48
        image_w, image_h = cw - 16, ch * 0.48
        if photos:
            # Crop-to-fill the full image area so no empty bands appear.
            _draw_image_cover(c, photos[0], image_x, image_y, image_w, image_h)
        else:
            c.setFillColor(PALE)
            c.rect(image_x, image_y, image_w, image_h, fill=1, stroke=0)
            c.setFillColor(MUTED)
            c.setFont("Helvetica", 8)
            c.drawCentredString(image_x + image_w / 2, image_y + image_h / 2, "IMAGE NOT PROVIDED")

        # Small gallery thumbnails from the item's remaining uploaded photos.
        if len(photos) > 1:
            thumb = 29
            for index, photo in enumerate(photos[1:4]):
                tx = x + cw - 12 - (index + 1) * (thumb + 4)
                ty = image_y + 7
                _draw_image_cover(c, photo, tx, ty, thumb, thumb)

        content_top = image_y - 11
        c.setFillColor(ORANGE)
        c.setFont("Helvetica-Bold", 7)
        c.drawString(x + 12, content_top, f"{number:02d}")
        c.setFillColor(MUTED)
        c.setFont("Helvetica-Bold", 6.4)
        c.drawRightString(x + cw - 12, content_top, f"SKU  {str(item.sku)[:25]}")

        name = str(item.name or "Untitled product").strip()
        name_style = ParagraphStyle(
            "gridProductName", fontName="Times-Bold", fontSize=12.5, leading=14,
            textColor=NAVY_DARK,
        )
        name_p = Paragraph(escape(name), name_style)
        _, name_h = name_p.wrap(cw - 24, 40)
        name_p.drawOn(c, x + 12, content_top - 8 - name_h)

        desc = (item.description or "").strip()
        if len(desc) > 120:
            desc = desc[:117].rsplit(" ", 1)[0] + "..."
        desc_style = ParagraphStyle(
            "gridProductDesc", fontName="Helvetica", fontSize=6.6, leading=8,
            textColor=MUTED,
        )
        desc_p = Paragraph(escape(desc) if desc else "Product details available on request.", desc_style)
        _, desc_h = desc_p.wrap(cw - 24, 27)
        desc_y = content_top - 14 - name_h - desc_h
        desc_p.drawOn(c, x + 12, desc_y)

        # Commercial details: high-contrast price and MOQ.
        detail_y = y + 37
        c.setFillColor(PALE)
        c.roundRect(x + 10, detail_y - 25, cw - 20, 34, 5, fill=1, stroke=0)
        split = x + cw * 0.58
        c.setFillColor(MUTED)
        c.setFont("Helvetica-Bold", 5.8)
        c.drawString(x + 17, detail_y + 1, "WHOLESALE PRICE / UNIT")
        c.drawString(split, detail_y + 1, "MINIMUM ORDER")
        c.setFillColor(NAVY)
        c.setFont("Helvetica-Bold", 10.2)
        c.drawString(x + 17, detail_y - 15, _money(item.unit_price))
        c.setFont("Helvetica-Bold", 9)
        c.drawString(split, detail_y - 15, f"{item.moq} units")

        dimensions = (
            f"{item.length_cm} × {item.width_cm} × {item.height_cm} cm"
            if item.length_cm and item.width_cm and item.height_cm else "Not specified"
        )
        c.setFillColor(MUTED)
        c.setFont("Helvetica", 6.5)
        c.drawString(x + 12, y + 10, f"UNIT DIMENSIONS  {dimensions}")
        c.setFillColor(ORANGE)
        c.circle(x + cw - 15, y + 12, 2.2, fill=1, stroke=0)

    def draw(self):
        c, w, h = self.canv, self.width, self.height
        c.saveState()
        c.setFillColor(CREAM)
        c.rect(0, 0, w, h, fill=1, stroke=0)
        gap = 12
        cw = (w - gap) / 2
        ch = (h - gap * 2) / 3
        positions = [
            (0, h - ch),
            (cw + gap, h - ch),
            (0, h - ch * 2 - gap),
            (cw + gap, h - ch * 2 - gap),
            (0, 0),
            (cw + gap, 0),
        ]
        for index, item in enumerate(self.items):
            x, y = positions[index]
            self._card(c, item, self.photos[index], x, y, cw, ch,
                       self.start_number + index)
        c.restoreState()


def _page_chrome(canvas, doc):
    if doc.page == 1:
        return
    canvas.saveState()
    width, height = A4
    canvas.setFillColor(CREAM)
    canvas.rect(0, 0, width, height, fill=1, stroke=0)
    canvas.setFillColor(NAVY)
    canvas.setFont("Helvetica-Bold", 8)
    canvas.drawString(38, height - 25, "OMABUY  /  WHOLESALE COLLECTION")
    canvas.setFillColor(MUTED)
    canvas.setFont("Helvetica", 7)
    canvas.drawRightString(width - 38, height - 25, "PRODUCTS & PRICING")
    canvas.setStrokeColor(LINE)
    canvas.line(38, height - 34, width - 38, height - 34)
    canvas.line(38, 29, width - 38, 29)
    canvas.setFillColor(MUTED)
    canvas.setFont("Helvetica", 6.8)
    canvas.drawString(38, 17, "WHOLESALE CATALOGUE  •  PRICES SHOWN PER UNIT")
    canvas.drawRightString(width - 38, 17, f"PAGE {doc.page:02d}")
    canvas.restoreState()


def render_catalog_pdf(catalog, settings, valid_as_of=None):
    items = sorted(catalog.items, key=lambda item: (item.sort_order, item.id))
    if not items:
        raise ValueError("Add at least one product to the catalog before generating a PDF.")
    valid_as_of = valid_as_of or (catalog.updated_at or datetime.utcnow()).date()
    logo = _logo(settings)
    output = io.BytesIO()
    doc = SimpleDocTemplate(
        output, pagesize=A4, rightMargin=30, leftMargin=30,
        topMargin=42, bottomMargin=38, title="OmaBuy Wholesale Product Catalogue",
        author=getattr(settings, "business_name", None) or "OmaBuy",
        subject=f"Wholesale product catalogue current as of {_date(valid_as_of)}",
    )
    story = [EditorialCover(doc.width - 12, doc.height - 12, catalog, settings, valid_as_of, logo, items)]
    for offset in range(0, len(items), 6):
        story.append(PageBreak())
        story.append(ProductGridPage(items[offset:offset + 6], doc.width - 12, doc.height - 12, offset + 1))
    doc.build(story, onFirstPage=_page_chrome, onLaterPages=_page_chrome)
    return output.getvalue(), valid_as_of
