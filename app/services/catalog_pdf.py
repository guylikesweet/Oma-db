"""Premium, multi-page OmaBuy product catalog PDF renderer.

Uses ReportLab Platypus for document pagination and Flowables for a designed
cover and editorial product cards. Images are resized before embedding so a
large camera original cannot create an unexpectedly huge PDF.
"""
import io
import os
from datetime import datetime
from decimal import Decimal

from PIL import Image, ImageOps, UnidentifiedImageError
from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.utils import ImageReader
from reportlab.platypus import (
    Flowable, PageBreak, Paragraph, SimpleDocTemplate, Spacer,
)

GREEN = colors.HexColor("#039664")
DARK_GREEN = colors.HexColor("#07543D")
ORANGE = colors.HexColor("#FC4300")
INK = colors.HexColor("#18231E")
MUTED = colors.HexColor("#64736B")
PALE = colors.HexColor("#F1F7F3")
LINE = colors.HexColor("#DCE8E0")
WHITE = colors.white
PAGE_W, PAGE_H = A4


def _money(value):
    try:
        return f"NGN {Decimal(str(value)):,.2f}"
    except Exception:
        return f"₦{value}"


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


def _photo_bytes(image_row):
    """Normalize catalog imagery to a predictable, print-friendly JPEG."""
    try:
        with Image.open(io.BytesIO(image_row.image_data)) as source:
            image = ImageOps.exif_transpose(source).convert("RGB")
            image.thumbnail((1500, 1500), Image.Resampling.LANCZOS)
            output = io.BytesIO()
            image.save(output, format="JPEG", quality=84, optimize=True)
            return output.getvalue()
    except (UnidentifiedImageError, OSError, ValueError):
        return None


class CatalogCover(Flowable):
    def __init__(self, width, height, catalog, settings, valid_as_of, logo_bytes):
        super().__init__()
        self.width, self.height = width, height
        self.catalog, self.settings = catalog, settings
        self.valid_as_of, self.logo_bytes = valid_as_of, logo_bytes

    def wrap(self, availWidth, availHeight):
        return self.width, self.height

    def draw(self):
        c = self.canv
        w, h = self.width, self.height
        c.saveState()
        c.setFillColor(DARK_GREEN)
        c.roundRect(0, 0, w, h, 18, fill=1, stroke=0)
        c.setFillColor(GREEN)
        c.circle(w + 18, h - 55, 180, fill=1, stroke=0)
        c.setFillColor(ORANGE)
        c.roundRect(0, h - 13, w, 13, 6, fill=1, stroke=0)
        c.setFillColor(colors.Color(1, 1, 1, alpha=0.055))
        c.circle(25, 65, 145, fill=1, stroke=0)

        if self.logo_bytes:
            try:
                logo = ImageReader(io.BytesIO(self.logo_bytes))
                iw, ih = logo.getSize()
                scale = min(112 / max(iw, 1), 58 / max(ih, 1))
                c.drawImage(logo, 28, h - 91, width=iw * scale, height=ih * scale,
                            preserveAspectRatio=True, mask="auto")
            except Exception:
                pass

        c.setFillColor(colors.HexColor("#D5E9DE"))
        c.setFont("Helvetica-Bold", 8)
        brand_label = (getattr(self.settings, "business_name", None) or "OMABUY").upper()[:32]
        c.drawRightString(w - 28, h - 60, brand_label)

        y = h - 205
        c.setFillColor(colors.HexColor("#A8DCC2"))
        c.setFont("Helvetica-Bold", 9)
        c.drawString(30, y, "THE OMA PRODUCT COLLECTION")
        y -= 48
        c.setFillColor(WHITE)
        c.setFont("Helvetica-Bold", 34)
        c.drawString(28, y, "Meet Oma.")
        y -= 35
        c.setFillColor(colors.HexColor("#FFD0B9"))
        tagline = (self.catalog.tagline or "Making trading and financing easier.").strip()[:100]
        tagline_style = ParagraphStyle(
            "coverTagline", fontName="Helvetica-Bold", fontSize=14.5, leading=18,
            textColor=colors.HexColor("#FFD0B9"),
        )
        tagline_paragraph = Paragraph(
            tagline.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"),
            tagline_style,
        )
        _, tagline_h = tagline_paragraph.wrap(w - 62, 46)
        tagline_paragraph.drawOn(c, 30, y - tagline_h)
        y -= tagline_h + 25

        about = (self.catalog.about_text or "").strip()
        if len(about) > 360:
            about = about[:357].rsplit(" ", 1)[0].rstrip() + "..."
        pstyle = ParagraphStyle(
            "coverAbout", fontName="Helvetica", fontSize=10.5, leading=17,
            textColor=colors.HexColor("#F0F7F2"), alignment=TA_LEFT,
        )
        paragraph = Paragraph(about.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"), pstyle)
        _, ph = paragraph.wrap(w - 62, 210)
        paragraph.drawOn(c, 30, y - ph)
        y -= ph + 34

        c.setStrokeColor(colors.Color(1, 1, 1, alpha=0.25))
        c.setLineWidth(0.8)
        c.line(30, y, w - 30, y)
        y -= 30

        highlights = [
            ("01", "Trade made clearer", "Product details presented with care and transparency."),
            ("02", "Built for business", "A practical collection for buyers, retailers and growing businesses."),
            ("03", "A partner in progress", "Oma's focus is making trading and financing easier."),
        ]
        for number, title, body in highlights:
            c.setFillColor(ORANGE)
            c.setFont("Helvetica-Bold", 10)
            c.drawString(31, y, number)
            c.setFillColor(WHITE)
            c.setFont("Helvetica-Bold", 10)
            c.drawString(62, y, title)
            c.setFillColor(colors.HexColor("#D4E7DC"))
            c.setFont("Helvetica", 8.2)
            c.drawString(62, y - 14, body[:100])
            y -= 48

        c.setStrokeColor(colors.Color(1, 1, 1, alpha=0.25))
        c.line(30, 94, w - 30, 94)
        c.setFillColor(colors.HexColor("#D6E9DE"))
        c.setFont("Helvetica-Bold", 7.5)
        c.drawString(30, 76, "CONNECT WITH OMA")
        contact = []
        for value in (
            getattr(self.settings, "business_phone", None),
            getattr(self.settings, "business_address", None),
            self.catalog.contact_email,
            self.catalog.website,
            getattr(self.settings, "instagram_handle", None),
        ):
            if value and str(value).strip():
                contact.append(str(value).strip())
        c.setFillColor(WHITE)
        c.setFont("Helvetica", 8)
        c.drawString(30, 59, "  •  ".join(contact)[:125] or "Contact details available from Oma.")
        c.setFillColor(colors.HexColor("#A8DCC2"))
        c.setFont("Helvetica-Bold", 8)
        c.drawString(30, 27, f"CATALOG CURRENT AS OF  {_date(self.valid_as_of).upper()}")
        c.setFillColor(colors.HexColor("#A8DCC2"))
        c.drawRightString(w - 30, 27, "01  /  OMA PRODUCT COLLECTION")
        c.restoreState()


class ProductCard(Flowable):
    def __init__(self, item, width, height, position):
        super().__init__()
        self.item, self.width, self.height = item, width, height
        self.position = position
        images = sorted(item.images, key=lambda x: (not x.is_thumbnail, x.sort_order, x.id))
        self.photos = []
        for row in images[:4]:
            photo = _photo_bytes(row)
            if photo:
                self.photos.append(photo)
        self.extra_photo_count = max(0, len(images) - 4)
        self.photo = self.photos[0] if self.photos else None

    def wrap(self, availWidth, availHeight):
        return self.width, self.height

    def draw(self):
        c = self.canv
        w, h = self.width, self.height
        c.saveState()
        c.setFillColor(WHITE)
        c.setStrokeColor(LINE)
        c.setLineWidth(0.8)
        c.roundRect(0, 0, w, h, 12, fill=1, stroke=1)

        image_x, image_y = 12, 12
        image_w, image_h = w * 0.405, h - 24
        gallery_h = 48 if len(self.photos) > 1 else 0
        main_h = image_h - gallery_h - (7 if gallery_h else 0)
        c.setFillColor(PALE)
        c.roundRect(image_x, image_y, image_w, image_h, 8, fill=1, stroke=0)
        if self.photo:
            try:
                reader = ImageReader(io.BytesIO(self.photo))
                iw, ih = reader.getSize()
                scale = min((image_w - 12) / iw, (main_h - 12) / ih)
                dw, dh = iw * scale, ih * scale
                c.drawImage(reader, image_x + (image_w - dw) / 2,
                            image_y + gallery_h + (main_h - dh) / 2,
                            width=dw, height=dh, preserveAspectRatio=True, mask="auto")
            except Exception:
                pass
        else:
            c.setFillColor(MUTED)
            c.setFont("Helvetica", 9)
            c.drawCentredString(image_x + image_w / 2, image_y + image_h / 2, "PRODUCT IMAGE")
        if gallery_h:
            thumb_w = min(48, (image_w - 20) / 3)
            thumb_h = 38
            for photo_index, photo in enumerate(self.photos[1:4]):
                try:
                    reader = ImageReader(io.BytesIO(photo))
                    iw, ih = reader.getSize()
                    scale = min((thumb_w - 4) / iw, (thumb_h - 4) / ih)
                    dw, dh = iw * scale, ih * scale
                    tx = image_x + 6 + photo_index * (thumb_w + 5)
                    ty = image_y + 5
                    c.setFillColor(WHITE)
                    c.roundRect(tx, ty, thumb_w, thumb_h, 4, fill=1, stroke=0)
                    c.drawImage(reader, tx + (thumb_w - dw) / 2,
                                ty + (thumb_h - dh) / 2,
                                width=dw, height=dh, preserveAspectRatio=True, mask="auto")
                except Exception:
                    pass
            if self.extra_photo_count:
                c.setFillColor(DARK_GREEN)
                c.setFont("Helvetica-Bold", 6.5)
                c.drawRightString(image_x + image_w - 7, image_y + 18,
                                  f"+{self.extra_photo_count} more")

        x = image_x + image_w + 18
        right = w - 18
        content_w = right - x
        c.setFillColor(ORANGE)
        c.roundRect(x, h - 34, 58, 17, 7, fill=1, stroke=0)
        c.setFillColor(WHITE)
        c.setFont("Helvetica-Bold", 7)
        c.drawCentredString(x + 29, h - 28, f"ITEM {self.position:02d}")
        c.setFillColor(MUTED)
        c.setFont("Helvetica-Bold", 7.2)
        c.drawRightString(right, h - 28, f"SKU  {self.item.sku[:24]}")

        name_style = ParagraphStyle(
            "productName", fontName="Helvetica-Bold", fontSize=17, leading=20,
            textColor=INK, spaceAfter=0,
        )
        product_name = self.item.name.strip()
        if len(product_name) > 140:
            product_name = product_name[:137].rsplit(" ", 1)[0].rstrip() + "..."
        name = Paragraph(
            product_name.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"),
            name_style,
        )
        _, name_h = name.wrap(content_w, 65)
        name.drawOn(c, x, h - 53 - name_h)

        y = h - 67 - name_h
        description = (self.item.description or "A carefully selected product from the Oma collection.").strip()
        if len(description) > 240:
            description = description[:237].rsplit(" ", 1)[0].rstrip() + "..."
        desc_style = ParagraphStyle(
            "productDescription", fontName="Helvetica", fontSize=8.4, leading=12,
            textColor=MUTED,
        )
        desc = Paragraph(description.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"), desc_style)
        _, desc_h = desc.wrap(content_w, 76)
        desc.drawOn(c, x, y - desc_h)
        y -= desc_h + 15

        c.setFillColor(PALE)
        c.roundRect(x, y - 42, content_w, 42, 7, fill=1, stroke=0)
        c.setFillColor(DARK_GREEN)
        c.setFont("Helvetica-Bold", 7)
        c.drawString(x + 9, y - 15, "UNIT PRICE")
        c.setFont("Helvetica-Bold", 15)
        c.drawString(x + 9, y - 33, _money(self.item.unit_price))
        y -= 57

        specs = [
            ("MINIMUM ORDER", f"{self.item.moq} units"),
            ("UNIT DIMENSIONS", f"{self.item.length_cm} × {self.item.width_cm} × {self.item.height_cm} cm"),
        ]
        for label, value in specs:
            c.setFillColor(MUTED)
            c.setFont("Helvetica-Bold", 6.8)
            c.drawString(x, y, label)
            c.setFillColor(INK)
            c.setFont("Helvetica-Bold", 8.4)
            c.drawString(x, y - 13, value[:46])
            y -= 35

        c.setFillColor(GREEN)
        c.setFont("Helvetica-Bold", 7)
        c.drawString(x, 22, "OMA  •  TRADE WITH CONFIDENCE")
        c.restoreState()


def _page_chrome(canvas, doc):
    if doc.page == 1:
        return
    canvas.saveState()
    width, height = A4
    canvas.setStrokeColor(LINE)
    canvas.setLineWidth(0.6)
    canvas.line(38, height - 34, width - 38, height - 34)
    canvas.setFillColor(DARK_GREEN)
    canvas.setFont("Helvetica-Bold", 8)
    logo_bytes = getattr(doc, "logo_bytes", None)
    if logo_bytes:
        try:
            logo = ImageReader(io.BytesIO(logo_bytes))
            iw, ih = logo.getSize()
            scale = min(26 / max(iw, 1), 18 / max(ih, 1))
            canvas.drawImage(logo, 38, height - 30, width=iw * scale, height=ih * scale,
                             preserveAspectRatio=True, mask="auto")
            canvas.drawString(70, height - 25, "OMA BUY")
        except Exception:
            canvas.drawString(38, height - 25, "OMA BUY")
    else:
        canvas.drawString(38, height - 25, "OMA BUY")
    canvas.setFillColor(MUTED)
    canvas.setFont("Helvetica", 7.5)
    canvas.drawRightString(width - 38, height - 25, "PRODUCT COLLECTION")
    canvas.line(38, 29, width - 38, 29)
    canvas.setFillColor(MUTED)
    canvas.setFont("Helvetica", 7)
    canvas.drawString(38, 17, f"CATALOG CURRENT AS OF  {doc.valid_as_of.strftime('%d %b %Y').upper()}")
    canvas.drawRightString(width - 38, 17, f"PAGE {doc.page}")
    canvas.restoreState()


def render_catalog_pdf(catalog, settings, valid_as_of=None):
    items = sorted(catalog.items, key=lambda item: (item.sort_order, item.id))
    if not items:
        raise ValueError("Add at least one product to the catalog before generating a PDF.")
    valid_as_of = valid_as_of or (catalog.updated_at or datetime.utcnow()).date()
    logo = _logo(settings)
    output = io.BytesIO()
    doc = SimpleDocTemplate(
        output, pagesize=A4, rightMargin=38, leftMargin=38,
        topMargin=48, bottomMargin=42, title="OmaBuy Product Catalog",
        author=getattr(settings, "business_name", None) or "OmaBuy",
        subject=f"Product catalog current as of {_date(valid_as_of)}",
    )
    doc.valid_as_of = valid_as_of
    doc.logo_bytes = logo
    story = [
        CatalogCover(doc.width - 12, doc.height - 12, catalog, settings, valid_as_of, logo),
        PageBreak(),
    ]
    card_h = 326
    for index, item in enumerate(items):
        story.append(ProductCard(item, doc.width - 12, card_h, index + 1))
        if index < len(items) - 1:
            story.append(Spacer(1, 12))
        if index < len(items) - 1 and (index + 1) % 2 == 0:
            story.append(PageBreak())
    doc.build(story, onFirstPage=_page_chrome, onLaterPages=_page_chrome)
    return output.getvalue(), valid_as_of
