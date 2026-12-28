import fontUrl from '../assets/Inter-Report.ttf?url'
import { csvCell, date, local } from '../utils/model'
import { strToU8, zipSync } from 'fflate'
export function download(data, name, type) {
  const a = document.createElement('a')
  a.href = URL.createObjectURL(new Blob([data], { type }))
  a.download = name
  a.click()
  setTimeout(() => URL.revokeObjectURL(a.href), 30000)
}
const xml = (s) =>
  String(s ?? '')
    .replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
function xlsx(rows) {
  const ns = 'http://schemas.openxmlformats.org'
  const rel = (kind, path) =>
    '<Relationships xmlns="' +
    ns +
    '/package/2006/relationships"><Relationship Id="rel1" Type="' +
    ns +
    '/officeDocument/2006/relationships/' +
    kind +
    '" Target="' +
    path +
    '"/></Relationships>'
  const file = {
    '[Content_Types].xml':
      '<Types xmlns="' +
      ns +
      '/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/report.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
    '_rels/.rels': rel('officeDocument', 'xl/workbook.xml'),
    'xl/workbook.xml':
      '<workbook xmlns="' +
      ns +
      '/spreadsheetml/2006/main" xmlns:r="' +
      ns +
      '/officeDocument/2006/relationships"><sheets><sheet name="FRB" sheetId="1" r:id="rel1"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels': rel('worksheet', 'worksheets/report.xml'),
    'xl/worksheets/report.xml':
      '<worksheet xmlns="' +
      ns +
      '/spreadsheetml/2006/main"><cols><col min="1" max="24" width="23" customWidth="1"/></cols><sheetData>' +
      rows
        .map(
          (r) =>
            '<row>' +
            r
              .map((v) => '<c t="inlineStr"><is><t xml:space="preserve">' + xml(v) + '</t></is></c>')
              .join('') +
            '</row>',
        )
        .join('') +
      '</sheetData></worksheet>',
  }
  return zipSync(Object.fromEntries(Object.entries(file).map(([k, v]) => [k, strToU8(v)])))
}
export async function exportRows(format, title, filters, headers, rows) {
  const name = 'FRB-' + title.replace(/[^a-zA-Z0-9]+/g, '-') + '-' + local(Date.now(), false)
  if (format === 'CSV')
    return download(
      '\uFEFF' + [headers, ...rows].map((r) => r.map(csvCell).join(';')).join('\r\n'),
      name + '.csv',
      'text/csv;charset=utf-8',
    )
  if (format === 'Excel')
    return download(
      xlsx([headers, ...rows]),
      name + '.xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    )
  const [{ jsPDF }, { autoTable }] = await Promise.all([import('jspdf'), import('jspdf-autotable')])
  const pdf = new jsPDF({ orientation: 'landscape', format: headers.length > 9 ? 'a3' : 'a4' })
  const bytes = new Uint8Array(await (await fetch(fontUrl)).arrayBuffer())
  let binary = ''
  for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i, i + 8192))
  pdf.addFileToVFS('Inter-Report.ttf', btoa(binary))
  pdf.addFont('Inter-Report.ttf', 'InterFRB', 'normal')
  pdf.setFont('InterFRB', 'normal')
  const width = pdf.internal.pageSize.getWidth(),
    height = pdf.internal.pageSize.getHeight()
  const logo = new Image()
  logo.src = './mark.svg'
  await logo.decode()
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 120
  canvas.getContext('2d').drawImage(logo, 0, 0, 120, 120)
  autoTable(pdf, {
    margin: { top: 35, bottom: 17 },
    head: [headers],
    body: rows,
    styles: { font: 'InterFRB', fontStyle: 'normal', fontSize: 8, cellPadding: 2, overflow: 'linebreak' },
    headStyles: { fontStyle: 'normal', fillColor: [6, 75, 164] },
  })
  const n = pdf.getNumberOfPages()
  for (let i = 1; i <= n; i++) {
    pdf.setPage(i)
    pdf.addImage(canvas, 'PNG', 14, 10, 12, 12)
    pdf
      .setTextColor('#103365')
      .setFontSize(16)
      .text('FRB  |  ' + title, 31, 16)
    pdf.setFontSize(9).text(date(Date.now()), width - 14, 16, { align: 'right' })
    pdf.text(pdf.splitTextToSize('Filtri · ' + (filters || 'Tutti'), width - 46).slice(0, 2), 31, 24)
    pdf.text('Francesco Redi    /    Documento riservato', 14, height - 9)
    pdf.text(i + ' / ' + n, width - 14, height - 9, { align: 'right' })
  }
  pdf.save(name + '.pdf')
}
