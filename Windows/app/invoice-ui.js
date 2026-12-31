async function loadInvoice() {
  const path = await pick('file')
  if (!path) return
  const items = await call('files', { paths: [path] })
  return invoiceEditor(await call('studio', { items, options: { mode: 'Read invoice draft' } }))
}
function invoiceEditor(initial = {}) {
  const rates = ['0', '5', '12', '18', '28']
  const blank = () => ({ description: '', quantity: 1, price: '100.00', tax: 18 })
  let rows = initial.lines || [blank()]
  const value = () =>
    rows.map((_, i) => ({
      description: val('item' + i),
      quantity: val('qty' + i),
      price: val('price' + i),
      tax: val('rate' + i),
    }))
  const options = () => ({
    layout: val('invoiceType'),
    currency: val('currency'),
    split: val('invoiceSplit'),
    seller: val('seller'),
    gstin: val('gstin'),
    buyer: val('buyer'),
    number: val('number'),
    date: val('invoiceDate'),
    terms: val('terms'),
    qr: val('qr'),
    lines: value(),
  })
  const money = (n) => (n / 100).toFixed(2)
  function preview() {
    const gst = val('invoiceType') === 'GST'
    $('#gstOptions').hidden = !gst
    $('#terms').closest('label').hidden = gst
    $('#currency').disabled = gst
    if (gst) $('#currency').value = 'INR'
    const out = $('#invoiceTotals')
    try {
      const { draft, subtotal, breakdown, total } = invoiceModel(options())
      out.textContent =
        'Subtotal ' +
        money(subtotal) +
        ' · ' +
        breakdown.map(([label, n]) => label + ' ' + money(n)).join(' · ') +
        ' · Total ' +
        draft.currency +
        ' ' +
        money(total)
    } catch (e) {
      out.textContent = e.message
    }
  }
  function renderRows() {
    $('#invoiceRows').innerHTML = rows
      .map(
        (row, i) =>
          '<fieldset><legend>Item ' +
          (i + 1) +
          '</legend>' +
          field('Description', 'item' + i, row.description) +
          '<div class="row wrap dimensions">' +
          field('Quantity', 'qty' + i, row.quantity, 'number') +
          field('Unit price', 'price' + i, row.price, 'number') +
          '<label>Tax % ' +
          select(rates, String(row.tax), preview, 'rate' + i) +
          '</label>' +
          btn(
            'Remove item ' + (i + 1),
            () => {
              rows = value()
              rows.splice(i, 1)
              renderRows()
              $('#item' + Math.min(i, rows.length - 1)).focus()
            },
            'minus',
            '',
            rows.length === 1
          ) +
          '</div></fieldset>'
      )
      .join('')
    for (const input of modal.querySelectorAll('[id^=price]')) input.step = '0.01'
    icons()
    sweep()
    preview()
  }
  const save = async (mode) => {
    const { draft } = invoiceModel(options())
    if (
      mode === 'Invoice' &&
      (!draft.seller ||
        !draft.buyer ||
        !draft.number ||
        !draft.date ||
        draft.lines.some((x) => !x.description))
    )
      throw Error('Complete the business, buyer, reference, date and each item description.')
    try {
      return await studioSave([], { ...draft, mode })
    } catch (error) {
      if (!modal.open) invoiceEditor(draft)
      throw error
    }
  }
  panel(
    'Invoice draft',
    '<div id="invoiceEditor" class="stack">' +
      '<div class="row wrap">Template ' +
      select(['GST', 'Services', 'Estimate', 'Receipt'], initial.layout || 'GST', preview, 'invoiceType') +
      ' Currency ' +
      select(['INR', 'USD', 'EUR', 'GBP', 'CAD', 'AUD'], initial.currency || 'INR', preview, 'currency') +
      '</div>' +
      field('Business', 'seller', initial.seller) +
      field('Bill to', 'buyer', initial.buyer) +
      '<div class="row wrap">' +
      field('Reference', 'number', initial.number ?? '001') +
      field('Date', 'invoiceDate', initial.date ?? new Date().toLocaleDateString()) +
      '</div>' +
      '<div id="gstOptions">' +
      field('GSTIN', 'gstin', initial.gstin) +
      ' Tax breakdown ' +
      select(['IGST', 'CGST + SGST'], initial.split || 'IGST', preview, 'invoiceSplit') +
      '</div>' +
      field('Terms or payment method', 'terms', initial.terms) +
      '<div id="invoiceRows" class="stack"></div>' +
      btn(
        'Add item',
        () => {
          if (rows.length >= 12) throw Error('Use up to 12 items.')
          rows = [...value(), blank()]
          renderRows()
          $('#item' + (rows.length - 1)).focus()
        },
        'plus'
      ) +
      field('Optional QR text', 'qr', initial.qr) +
      '<small>Use whole quantities. Tax rounds per item to the nearest minor unit. Check regional rules and amounts. Drafts save all fields, including QR text, as unencrypted local files.</small></div>',
    '<div id="invoiceTotals" role="status"></div>' +
      btn('Cancel', closeDialog) +
      btn('Save editable draft…', () => save('Invoice draft')) +
      primary('Save PDF…', () => save('Invoice')),
    710
  )
  renderRows()
  $('#invoiceEditor').oninput = preview
}
