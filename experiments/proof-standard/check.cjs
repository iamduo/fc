'use strict'

// Run with node experiments/proof-standard/check.cjs after packing the study. Each scenario uses a fresh browser context.
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const path = require('node:path')
const {pathToFileURL} = require('node:url')
const {chromium} = require('playwright')
const diagnostics = path.resolve(__dirname, '../../.work/proof-qa')
const file = pathToFileURL(path.resolve(__dirname, '../../output/Film Computer/index.html')).href
const render = path.resolve(__dirname, '../../.work/render')
const counts = {stock: 3, develop: 5, output: 4, finish: 3}

async function slide(page, start, end, touch) {
  const center = async el => {
    const b = await el.boundingBox()
    assert(b && b.width && b.height, 'Cannot drag a hidden choice')
    return {x: b.x + b.width / 2, y: b.y + b.height / 2}
  }
  const a = await center(start), b = await center(end)
  const session = touch ? await page.context().newCDPSession(page) : null
  const dispatch = (type, point) => session.send('Input.dispatchTouchEvent',
    {type, touchPoints: point ? [{id: 1, ...point}] : []})
  if (touch) await dispatch('touchStart', a)
  else {
    await page.mouse.move(a.x, a.y)
    await page.mouse.down()
  }
  await page.waitForTimeout(350) // Hold before sliding across the intervening proofs.
  for (let i = 1; i <= 12; i++) {
    const x = a.x + (b.x - a.x) * i / 12, y = a.y + (b.y - a.y) * i / 12
    if (touch) await dispatch('touchMove', {x, y})
    else await page.mouse.move(x, y)
  }
  if (touch) {
    await dispatch('touchEnd')
    await session.detach()
  } else await page.mouse.up()
}

async function scenario(browser, {name, viewport, touch = false, selection}) {
  const context = await browser.newContext({viewport, hasTouch: touch, acceptDownloads: true})
  const page = await context.newPage()
  page.setDefaultTimeout(5000)
  const errors = []
  page.on('pageerror', err => errors.push(err.message))
  page.on('requestfailed', req => {
    const reason = req.failure()?.errorText
    if (reason !== 'net::ERR_ABORTED') errors.push(reason + ' ' + req.url().slice(0, 180))
  })
  const visible = selector => page.locator(selector + ':visible').first()
  const action = id => visible('[data-action="' + id + '"]')
  const nav = id => visible('[data-page="' + id + '"]')
  const frame = visible('[data-frame="0"]')
  const choice = n => visible('[data-choice="' + n + '"]')
  const activate = el => touch ? el.tap() : el.click()
  const screenshot = async id => {
    if (id !== 'failure') {
      await page.waitForFunction(() => document.images.length &&
        [...document.images].every(im => im.naturalWidth > 0))
      assert(await page.evaluate(() => document.body.scrollWidth <= innerWidth), 'Unexpected horizontal scroll')
    }
    await page.screenshot({path: path.join(diagnostics, name + '-' + id + '.png')})
  }
  let step = 'library'

  async function visit(id) {
    step = id
    if (!(await nav(id).isVisible()) && await frame.isVisible()) await activate(frame)
    await activate(nav(id))
  }

  async function checkDownload(kind, fixture) {
    step = 'download ' + kind
    const [download] = await Promise.all([
      page.waitForEvent('download', {timeout: 10000}),
      activate(visible('[data-download="' + kind + '"][href]'))
    ])
    assert.equal(await download.failure(), null, kind + ' download failed')
    const bytes = await fs.readFile(await download.path())
    const expected = await fs.readFile(path.join(render, fixture))
    assert(bytes.equals(expected), download.suggestedFilename() + ' (' + bytes.length +
      ' bytes) does not match ' + fixture + ' (' + expected.length + ' bytes)')
    console.log(name, kind, 'matches', fixture, bytes.length, 'bytes')
  }

  try {
    await page.goto(file, {waitUntil: 'load', timeout: 30000})
    await frame.waitFor()
    await screenshot('library')
    if (selection) {
      await activate(frame)
      for (const [id, count] of Object.entries(counts)) {
        await visit(id)
        await choice(count - 1).waitFor()
        const ids = await page.locator('[data-choice]:visible').evaluateAll(els =>
          [...new Set(els.map(el => Number(el.dataset.choice)))].sort((a, b) => a - b))
        assert.deepEqual(ids, Array.from({length: count}, (_, i) => i), id + ' proof choices')
        if (id === 'develop') {
          await slide(page, choice(2), choice(selection[id]), touch)
          await screenshot(id)
        } else await activate(choice(selection[id]))
        const keep = action('keep')
        if (await keep.isVisible() && await keep.isEnabled()) await activate(keep)
      }
      await visit('export')
      await screenshot('export')
      const jpeg = ['stock', 'develop', 'output', 'finish'].map(id => selection[id]).join('-') + '.jpg'
      await checkDownload('jpeg', jpeg)
      await checkDownload('recipe', jpeg + '.film.json')
      await checkDownload('source', '0.png')
    } else {
      const frames = () => page.locator('[data-frame]:visible').count()
      const all = await frames()
      assert(all > 1, 'Expected a contact sheet with several photographs')
      await activate(frame)
      step = 'pick'
      await activate(action('pick'))
      await visit('library')
      step = 'picks filter'
      await activate(action('picks'))
      assert(await frames() < all, 'Picks should narrow the contact sheet')
      await activate(action('picks'))
      assert.equal(await frames(), all, 'Disabling Picks should restore the contact sheet')
      await activate(frame)
      await visit('develop')
      await activate(choice(1))
      await activate(action('keep'))
      if (!(await action('undo').isVisible())) await visit('history')
      step = 'undo / redo'
      await activate(action('undo'))
      await activate(action('redo'))
      await visit('history')
      await screenshot('history')
      step = 'keep a variation of an earlier proof'
      await activate(visible('[data-recall="0"]'))
      await visit('develop')
      await page.keyboard.press('4')
      assert(await choice(2).locator('.pencil').count(), 'Preview moved the saved circle')
      await page.keyboard.press('Enter')
      assert(await choice(3).locator('.pencil').count(), 'Return did not keep the variation')
      await activate(action('undo'))
      assert(await choice(2).locator('.pencil').count(), 'Undo did not return to the original')
      await activate(action('redo'))
      await visit('history')
      assert.equal(await page.locator('[data-recall]').count(), 3, 'Older print was lost')
      await activate(visible('[data-recall="1"]'))
      await visit('develop')
      step = 'strip'
      await activate(action('strip'))
      await activate(action('strip'))
      step = 'inspect'
      await activate(action('inspect'))
      const wipe = action('wipe')
      await wipe.waitFor()
      const range = await wipe.boundingBox()
      assert(range, 'Inspection wipe has no bounds')
      const before = await wipe.inputValue()
      await wipe.click({position: {x: range.width * 0.25, y: range.height / 2}})
      await wipe.click({position: {x: range.width * 0.78, y: range.height / 2}})
      assert.notEqual(await wipe.inputValue(), before, 'Wipe position did not change')
      await screenshot('inspect')
      await activate(action('close'))
    }
    step = 'guide links'
    await page.keyboard.press('?')
    await page.locator('dialog[open] a[href="standard.html"]').click()
    await page.locator('#identity').waitFor()
    assert.equal(await page.locator('section').count(), 9)
    await page.locator('figure a[href="index.html#develop"]').click()
    await choice(2).waitFor()
    assert.deepEqual(errors, [], 'Runtime or resource errors')
    console.log(name, 'passed')
  } catch (error) {
    await screenshot('failure').catch(() => {})
    console.error(name, 'failed at', step, errors, error)
    process.exitCode = 1
  } finally {
    await context.close()
  }
}

async function main() {
  const browser = await chromium.launch({channel: 'chrome', headless: true,
    args: ['--disable-background-networking']})
  try {
    await scenario(browser, {name: 'mouse', viewport: {width: 1440, height: 900},
      selection: {stock: 1, develop: 4, output: 2, finish: 0}})
    await scenario(browser, {name: 'touch', viewport: {width: 1194, height: 834}, touch: true,
      selection: {stock: 2, develop: 0, output: 3, finish: 2}})
    await scenario(browser, {name: 'portrait', viewport: {width: 834, height: 1194}, touch: true,
      selection: {stock: 2, develop: 4, output: 1, finish: 0}})
    await scenario(browser, {name: 'tools', viewport: {width: 1280, height: 880}})
  } finally {
    await browser.close()
  }
}
main().catch(error => { console.error(error); process.exitCode = 1 })
