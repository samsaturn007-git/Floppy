// Shared by Studio and the export worker. Recompute integer minor units from
// user-entered prices on every load. A saved draft never supplies totals.
function invoiceModel(o) {
  function valid(ok, msg = 'Review the invoice fields.') {
    if (!ok) throw Error(msg)
  }
  function text(value, max = 140) {
    const s = String(value ?? '').trim()
    valid(
      (value == null || ['string', 'number'].includes(typeof value)) &&
        s.length <= max &&
        !/[\x00-\x1f\u202a-\u202e\u2066-\u2069]/.test(s),
      'Shorten the field or remove control characters.'
    )
    return s
  }
  valid(o && typeof o === 'object')
  const layout = o.layout ?? 'GST',
    currency = layout === 'GST' ? 'INR' : (o.currency ?? 'INR')
  valid(
    ['GST', 'Services', 'Estimate', 'Receipt'].includes(layout) &&
      ['INR', 'USD', 'EUR', 'GBP', 'CAD', 'AUD'].includes(currency)
  )
  const split = layout === 'GST' ? (o.split ?? 'IGST') : 'Tax'
  valid(['IGST', 'CGST + SGST', 'Tax'].includes(split) && (layout !== 'GST' || split !== 'Tax'))
  const raw = o.lines ?? [{ description: o.description, quantity: 1, price: o.amount, tax: o.tax }]
  valid(Array.isArray(raw) && raw.length > 0 && raw.length <= 12, 'Use 1–12 items.')
  let subtotal = 0,
    tax = 0,
    central = 0
  const lines = raw.map((row) => {
    valid(
      row &&
        typeof row === 'object' &&
        ['string', 'number'].includes(typeof row.quantity) &&
        ['string', 'number'].includes(typeof row.tax)
    )
    const quantity = Number(row.quantity),
      rate = Number(row.tax)
    const price = text(row.price, 14)
    valid(
      /^\d{1,9}(?:\.\d{1,2})?$/.test(price) &&
        Number.isSafeInteger(quantity) &&
        quantity >= 1 &&
        quantity <= 9999,
      'Use a positive whole quantity and a unit price with up to two decimal places.'
    )
    valid([0, 5, 12, 18, 28].includes(rate) && String(row.tax).trim() !== '', 'Review the tax rate.')
    const [major, minor = ''] = price.split('.')
    const unit = Number(major) * 100 + Number(minor.padEnd(2, '0'))
    const amount = unit * quantity
    valid(unit > 0 && amount < 1e12, 'Review the item amount.')
    const extra = Math.floor((amount * rate + 50) / 100)
    subtotal += amount
    tax += extra
    central += Math.floor(extra / 2)
    return {
      description: text(row.description),
      quantity,
      price: (unit / 100).toFixed(2),
      tax: rate,
      amount,
      extra,
    }
  })
  const total = subtotal + tax
  valid(total < 1e12, 'Invoice total exceeds the template limit.')
  const breakdown =
    split === 'CGST + SGST'
      ? [
          ['CGST', central],
          ['SGST', tax - central],
        ]
      : [[split, tax]]
  const draft = {
    format: 'Floppy.Invoice.1',
    layout,
    currency,
    split,
    seller: text(o.seller),
    buyer: text(o.buyer),
    date: text(o.date, 48),
    number: text(o.number, 48),
    gstin: layout === 'GST' ? text(o.gstin, 48) : '',
    terms: layout === 'GST' ? '' : text(o.terms),
    qr: text(o.qr, 800),
    lines: lines.map(({ description, price, tax, quantity }) => ({ description, price, tax, quantity })),
  }
  return { draft, subtotal, lines, tax, total, breakdown }
}
if (typeof module !== 'undefined') module.exports = invoiceModel
