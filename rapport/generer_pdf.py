#!/usr/bin/env python3
"""Mettre en page rapport.md en PDF (dependance : pip install reportlab).

Ce programme sert uniquement a la mise en page du rapport, pas au chargement
ou a la transformation des donnees XML du projet.
"""
from html import escape
from pathlib import Path
import re

from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import (
    Paragraph,
    SimpleDocTemplate,
    Spacer,
    Table,
    TableStyle,
    XPreformatted,
)

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / "rapport.md"
DEST = ROOT / "rapport.pdf"

styles = getSampleStyleSheet()
styles.add(ParagraphStyle(name="ReportTitle", parent=styles["Title"], fontName="Helvetica-Bold", fontSize=16, leading=20, spaceAfter=10, textColor=colors.HexColor("#18344a")))
styles.add(ParagraphStyle(name="ReportH1", parent=styles["Heading1"], fontName="Helvetica-Bold", fontSize=12.5, leading=16, spaceBefore=11, spaceAfter=5, keepWithNext=True, textColor=colors.HexColor("#18344a")))
styles.add(ParagraphStyle(name="ReportH2", parent=styles["Heading2"], fontName="Helvetica-Bold", fontSize=10.5, leading=14, spaceBefore=7, spaceAfter=4, keepWithNext=True))
styles.add(ParagraphStyle(name="ReportBody", parent=styles["BodyText"], fontName="Helvetica", fontSize=9.4, leading=13.2, spaceAfter=6))
styles.add(ParagraphStyle(name="ReportBullet", parent=styles["ReportBody"], leftIndent=12, firstLineIndent=-8, spaceAfter=3))
styles.add(ParagraphStyle(name="ReportCode", fontName="Courier", fontSize=7.2, leading=9.2, leftIndent=6, spaceBefore=3, spaceAfter=6, backColor=colors.HexColor("#f1f4f6")))
styles.add(ParagraphStyle(name="ReportCell", parent=styles["ReportBody"], fontSize=9, leading=12, spaceAfter=0))


def inline(text):
    """Convertir seulement les conventions utilisees dans ce rapport."""
    text = escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r'<font name="Courier">\1</font>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    return text


def make_table(rows):
    formatted = [[Paragraph(inline(cell.strip()), styles["ReportCell"]) for cell in row] for row in rows]
    table = Table(formatted, colWidths=[125 * mm, 47 * mm], repeatRows=1, hAlign="LEFT")
    table.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#e7edf1")),
        ("GRID", (0, 0), (-1, -1), 0.35, colors.HexColor("#aab7bf")),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (-1, -1), 5),
        ("RIGHTPADDING", (0, 0), (-1, -1), 5),
        ("TOPPADDING", (0, 0), (-1, -1), 3),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 3),
    ]))
    return table


def build_story(lines):
    story = []
    i = 0
    while i < len(lines):
        line = lines[i].strip()
        if not line:
            i += 1
            continue
        if line.startswith("```"):
            i += 1
            block = []
            while i < len(lines) and not lines[i].strip().startswith("```"):
                block.append(lines[i].rstrip())
                i += 1
            story.append(XPreformatted(escape("\n".join(block), quote=False), styles["ReportCode"]))
            i += 1
            continue
        if line.startswith("| "):
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                row = [cell.strip() for cell in lines[i].strip().strip("|").split("|")]
                if not all(re.fullmatch(r"[\s:|-]+", cell) for cell in row):
                    rows.append(row)
                i += 1
            story.extend([make_table(rows), Spacer(1, 4 * mm)])
            continue
        if line.startswith("# "):
            story.append(Paragraph(inline(line[2:]), styles["ReportTitle"]))
        elif line.startswith("## "):
            story.append(Paragraph(inline(line[3:]), styles["ReportH1"]))
        elif line.startswith("### "):
            story.append(Paragraph(inline(line[4:]), styles["ReportH2"]))
        elif line.startswith("- "):
            story.append(Paragraph("- " + inline(line[2:]), styles["ReportBullet"]))
        else:
            story.append(Paragraph(inline(line), styles["ReportBody"]))
        i += 1
    return story


def footer(canvas, doc):
    canvas.saveState()
    canvas.setFont("Helvetica", 8)
    canvas.setFillColor(colors.HexColor("#53636f"))
    canvas.drawRightString(A4[0] - 19 * mm, 12 * mm, str(doc.page))
    canvas.restoreState()


def main():
    doc = SimpleDocTemplate(str(DEST), pagesize=A4, leftMargin=19 * mm,
                            rightMargin=19 * mm, topMargin=17 * mm, bottomMargin=18 * mm,
                            title="Mini-projet CABDD - Variante A",
                            author="Merzouk Amine et Megharba Samou")
    doc.build(build_story(SOURCE.read_text(encoding="utf-8").splitlines()),
              onFirstPage=footer, onLaterPages=footer)
    print(f"PDF cree : {DEST}")


if __name__ == "__main__":
    main()
