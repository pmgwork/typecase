// Generate fixtures with AdobeCompositeFontTests.swift first.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const fixtures = process.argv[2];
const source = (target, options) => fs.readFileSync(path.join(fixtures,
  `${target}${options.update ? '-update' : options.automated ? '-automated' : ''}.jsx`), 'utf8').replace(/^#target.*$/m, '');
const names = ['HiraKakuProN-W3', 'Helvetica', 'Courier', 'Times-Roman'];

// Illustrator production payloads are blocked by AdobeCompositeFontTests.
// Mock file-system success is not evidence of native loading/rendering safety.
function indesign(options = {}) {
  const alerts = [];
  let additions = 0, removed = 0, entryFailed = false, removalFailed = false;
  const fontObjects = names.map(postscriptName => ({postscriptName, status: options.unavailable ? 0 : 1}));
  fontObjects.everyItem = () => ({postscriptName: names});
  if (options.missing) fontObjects.everyItem = () => ({postscriptName: []});
  const entries = [];
  function entry(properties, index) {
    const item = {...properties};
    let font = properties.appliedFont;
    Object.defineProperties(item, {
      appliedFont: {enumerable: true, get: () => font, set(value) {
        if (options.entryFailure && index === (options.entryFailureIndex ?? 2) && !entryFailed) { entryFailed = true; throw new Error('failed'); }
        font = value;
      }},
      properties: {set(value) { Object.assign(item, value); }}
    });
    item.remove = () => {
      if (options.removeFailure && index === 7 && !removalFailed) { removalFailed = true; throw new Error('remove failed'); }
      return entries.splice(entries.indexOf(item), 1);
    };
    return item;
  }
  for (let i = 0; i < (options.exists ? 9 : 6); i++) entries.push(entry({
    appliedFont: fontObjects[0], relativeSize: 91, horizontalScale: 92, verticalScale: 93,
    baselineShift: 3, ...(i >= 6 ? {name: `Old-${i}`, customCharacters: `old${i}`, label: `label${i}`} : {})
  }, i));
  entries.add = properties => { const value = entry(properties, entries.length); entries.push(value); return value; };
  const snapshot = () => JSON.parse(JSON.stringify(entries.map(({remove, ...properties}) => properties)));
  const original = snapshot();
  const composite = {isValid: !!options.exists, name: 'TypeCase-Test', compositeFontEntries: entries, remove() { removed++; }};
  const app = {fonts: fontObjects, compositeFonts: {
    itemByName: () => composite,
    add() { additions++; return composite; }
  }};
  const result = vm.runInNewContext(source('indesign', options), {app, FontStatus: {INSTALLED: 1}, alert: text => alerts.push(text)});
  const blocked = options.missing || options.unavailable || (options.exists && !options.update);
  assert.equal(alerts.length, options.automated || options.update ? 0 : 1);
  if (options.automated || options.update) {
    assert(options.exists && !options.update && !options.missing && !options.unavailable
      ? result === 'TYPECASE_EXISTS' : blocked || options.entryFailure || options.removeFailure
        ? result.startsWith('TYPECASE_ERROR\n') : result === 'TYPECASE_OK');
  }
  if (blocked) { assert.equal(additions, 0); assert.deepEqual(snapshot(), original); }
  else if (options.entryFailure || options.removeFailure) {
    if (options.exists) { assert.equal(removed, 0); assert.deepEqual(snapshot(), original, 'Restore all original entries after update failure'); }
    else assert.equal(removed, 1, 'Failed new registration is removed');
  } else {
    assert.equal(additions, options.exists ? 0 : 1, 'Update preserves the existing composite identity');
    assert.equal(removed, 0);
    assert.equal(entries.length, 7, 'Obsolete custom sets are removed');
    assert.equal(entries[0].appliedFont.postscriptName, names[0]);
    assert.equal(entries[4].appliedFont.postscriptName, names[1]);
    assert.equal(entries[5].appliedFont.postscriptName, names[2]);
    assert.equal(entries[6].appliedFont.postscriptName, names[3]);
    assert.equal(entries[6].customCharacters, '!"#$%&\'()*+,-./¥');
  }
}

for (const automated of [false, true]) {
  for (const options of [{}, {exists: true}, {missing: true}, {unavailable: true}, {entryFailure: true}, {entryFailure: true, entryFailureIndex: 6}]) indesign({...options, automated});
}
for (const options of [{}, {exists: true}, {exists: true, entryFailure: true}, {exists: true, entryFailure: true, entryFailureIndex: 6}, {exists: true, removeFailure: true}, {exists: true, missing: true}]) indesign({...options, update: true});
{
  const prefixSource = source('indesign', {automated: true})
    .replace('"HiraKakuProN-W3"', '"Arial-BoldMT"')
    .replace('"Helvetica"', '"Arial"');
  const available = ['Courier', 'Times-Roman'];
  const fontObjects = available.map(postscriptName => ({postscriptName, status: 1}));
  fontObjects.everyItem = () => ({postscriptName: available});
  const app = {fonts: fontObjects, compositeFonts: {itemByName: () => ({isValid: false}), add() { throw new Error('should not add'); }}};
  const result = vm.runInNewContext(prefixSource, {app, FontStatus: {INSTALLED: 1}, alert() {}});
  const lines = result.split(/\r?\n/);
  assert(lines.includes('Arial-BoldMT') && lines.includes('Arial'),
         'Prefix font name must still be reported when longer font name is already missing');
  assert.equal(lines.filter(line => line === 'Arial-BoldMT').length, 1);
  assert.equal(lines.filter(line => line === 'Arial').length, 1);
}
console.log('PASS: InDesign registration, conflicts, updates, missing fonts and in-place rollback (mock APIs); Illustrator generation is blocked by Swift tests');
