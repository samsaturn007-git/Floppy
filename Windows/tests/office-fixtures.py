"""Optional real OOXML interop test for the trusted local layout engine."""
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import run
from docx import Document
from openpyxl import Workbook
from openpyxl.styles import Font
from pptx import Presentation
from pptx.util import Inches

with TemporaryDirectory() as directory:
    root = Path(directory)
    document = Document()
    document.add_heading("Layout check", 1)
    document.add_paragraph("Local document")
    document.add_picture("tests/sample.png", width=__import__("docx").shared.Inches(1))
    document.add_page_break()
    document.add_paragraph("Page two")
    document.save(root / "source.docx")
    workbook = Workbook()
    workbook.active["A1"] = "Invoice"
    workbook.active["A1"].font = Font(bold=True)
    workbook.active["B1"] = 1234
    workbook.active["B1"].number_format = "#,##0.00"
    workbook.save(root / "source.xlsx")
    slides = Presentation()
    for i in range(2):
        slide = slides.slides.add_slide(slides.slide_layouts[5])
        slide.shapes.title.text = f"Figure {i + 1}"
        slide.shapes.add_picture("tests/sample.png", Inches(1), Inches(2), width=Inches(2))
    slides.save(root / "source.pptx")
    run(["node", "tests/office.js", str(root)], check=True)
