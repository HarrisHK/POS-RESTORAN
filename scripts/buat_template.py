"""Membuat file Excel untuk impor menu.

Pemakaian:
  python3 scripts/buat_template.py OUTPUT.xlsx [daftar_menu.txt]

daftar_menu.txt (opsional): baris "== KATEGORI ==" lalu satu menu per baris.
Tanpa daftar menu, dibuat template kosong dengan contoh.
"""
import sys
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment
from openpyxl.worksheet.datavalidation import DataValidation

HEAD = PatternFill('solid', fgColor='1F6F5C')
NEED = PatternFill('solid', fgColor='FFF4D6')


def header(ws, cols, widths):
    ws.append(cols)
    for i, w in enumerate(widths):
        c = ws.cell(row=1, column=i + 1)
        c.font = Font(bold=True, color='FFFFFF')
        c.fill = HEAD
        ws.column_dimensions[c.column_letter].width = w
    ws.freeze_panes = 'A2'


def build(out, menu=None):
    wb = Workbook()
    ws = wb.active
    ws.title = 'Menu'
    header(ws, ['Nama', 'Kategori', 'Harga', 'Resep (opsional)'], [34, 20, 12, 50])
    rows = menu or [
        ('Nasi Goreng Ayam', 'Nasi', 25000, 'Nasi putih 1; Ayam 100; Telur 1'),
        ('Es Teh Manis', 'Minuman', 5000, ''),
    ]
    for r in rows:
        ws.append(list(r))
        if r[2] in (None, ''):
            ws.cell(row=ws.max_row, column=3).fill = NEED
    dv = DataValidation(type='whole', operator='greaterThanOrEqual', formula1='0', allow_blank=True,
                        error='Harga harus angka tanpa titik/Rp, contoh 25000')
    ws.add_data_validation(dv)
    dv.add(f'C2:C{max(ws.max_row, 2) + 500}')

    wb2 = wb.create_sheet('Bahan')
    header(wb2, ['Nama', 'Satuan', 'Stok minimum'], [28, 14, 14])
    if not menu:
        for r in [('Nasi putih', 'porsi', 20), ('Ayam', 'gram', 2000), ('Telur', 'butir', 30)]:
            wb2.append(list(r))

    p = wb.create_sheet('Petunjuk')
    p.column_dimensions['A'].width = 110
    for line in [
        'CARA MENGISI',
        '',
        'Sheet "Menu": satu baris = satu menu.',
        '  Nama     : nama menu persis seperti di struk.',
        '  Kategori : pengelompokan di layar kasir (Nasi, Mie, Minuman, ...).',
        '  Harga    : angka saja tanpa Rp dan titik, contoh 25000. Baris yang harganya kosong dilewati saat impor.',
        '  Resep    : boleh dikosongkan dulu. Format: nama bahan spasi jumlah, dipisah titik koma.',
        '             Contoh: Nasi putih 1; Ayam 100; Telur 1   (jumlah dalam satuan bahan, per 1 porsi)',
        '',
        'Sheet "Bahan": daftar bahan baku yang dipakai di resep. Boleh dikosongkan kalau belum pakai resep.',
        '  Satuan: gram, ml, butir, porsi, ikat, ekor, dll. Stok minimum: batas peringatan stok menipis.',
        '',
        'Menu atau bahan yang namanya sudah ada di aplikasi akan DIPERBARUI (harga/kategori), bukan dobel.',
        'Kolom resep yang kosong tidak menghapus resep yang sudah ada.',
        '',
        'Upload file ini di aplikasi: login owner > tab Menu > Impor dari Excel.',
    ]:
        p.append([line])
    p['A1'].font = Font(bold=True, size=13)
    wb.move_sheet('Petunjuk', offset=-2)
    wb.active = 1
    wb.save(out)


def parse_list(path):
    rows, cat = [], 'Lainnya'
    for line in open(path, encoding='utf-8'):
        line = line.strip()
        if not line:
            continue
        if line.startswith('=='):
            cat = line.strip('= ').strip()
            continue
        rows.append((line, cat, None, ''))
    return rows


if __name__ == '__main__':
    build(sys.argv[1], parse_list(sys.argv[2]) if len(sys.argv) > 2 else None)
