// Run AdobeCompositeFontTests.swift with a fixture directory first, then:
// node Tests/AdobeCompositeScriptTests.cjs /tmp/typecase-adobe-fixtures
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const fixtures = process.argv[2];
const source = target => fs.readFileSync(path.join(fixtures, `${target}.jsx`), 'utf8').replace(/^#target.*$/m, '');
const names = ['HiraKakuProN-W3', 'Helvetica', 'Courier', 'Times-Roman'];

function illustrator(options = {}) {
  const files = new Map();
  const folders = new Set(['/user']);
  const alerts = [];
  const target = '/user/Adobe/Adobe Illustrator 30/ja_JP/合成フォント/TypeCase-Test';
  if (options.exists) files.set(target, 'original');
  function Folder(name) { this.fsName = name; }
  Folder.userData = new Folder('/user');
  Object.defineProperties(Folder.prototype, {
    exists: { get() { return folders.has(this.fsName); } },
    parent: { get() { return new Folder(this.fsName.slice(0, this.fsName.lastIndexOf('/'))); } }
  });
  Folder.prototype.create = function () { folders.add(this.fsName); return true; };
  function File(name) { this.fsName = name; }
  Object.defineProperties(File.prototype, {
    exists: { get() { return files.has(this.fsName); } },
    length: { get() { return files.get(this.fsName)?.length ?? 0; } }
  });
  File.prototype.open = function () { files.set(this.fsName, ''); return true; };
  File.prototype.write = function (text) { files.set(this.fsName, options.writeFailure ? text.slice(0, 3) : text); return !options.writeFailure; };
  File.prototype.close = () => true;
  File.prototype.remove = function () { files.delete(this.fsName); return true; };
  File.prototype.rename = function (name) {
    if (options.renameFailure) return false;
    const destination = this.fsName.slice(0, this.fsName.lastIndexOf('/') + 1) + name;
    files.set(destination, files.get(this.fsName)); files.delete(this.fsName); this.fsName = destination; return true;
  };
  const app = {version: '30.8.2', locale: 'ja_JP', textFonts: {getByName(name) {
    if (options.missing || !names.includes(name)) throw new Error('missing');
    return {name};
  }}};
  vm.runInNewContext(source('illustrator'), {app, File, Folder, alert: text => alerts.push(text)});
  assert.equal(alerts.length, 1);
  if (options.exists) assert.equal(files.get(target), 'original');
  else if (options.missing || options.writeFailure || options.renameFailure) assert.equal(files.size, 0);
  else assert.deepEqual(Buffer.from(files.get(target), 'latin1'), fs.readFileSync(path.join(fixtures, 'custom.bin')));
  if (options.missing) assert.equal(folders.size, 1, 'Missing fonts must not create folders');
}

function indesign(options = {}) {
  const alerts = [];
  let additions = 0, removed = 0;
  const fontObjects = names.map(postscriptName => ({postscriptName, status: options.unavailable ? 0 : 1}));
  fontObjects.everyItem = () => ({postscriptName: names});
  if (options.missing) fontObjects.everyItem = () => ({postscriptName: []});
  let result;
  const app = {fonts: fontObjects, compositeFonts: {
    itemByName: () => ({isValid: !!options.exists}),
    add({name}) {
      additions++;
      const entries = Array.from({length: 6}, () => ({}));
      if (options.entryFailure) Object.defineProperty(entries[2], 'appliedFont', {set() { throw new Error('failed'); }});
      entries.add = entry => { entries.push(entry); return entry; };
      return result = {name, compositeFontEntries: entries, remove() { removed++; }};
    }
  }};
  vm.runInNewContext(source('indesign'), {app, FontStatus: {INSTALLED: 1}, alert: text => alerts.push(text)});
  assert.equal(alerts.length, 1);
  if (options.missing || options.unavailable || options.exists) assert.equal(additions, 0);
  else {
    assert.equal(additions, 1);
    if (options.entryFailure) assert.equal(removed, 1, 'Failed registration must roll back');
    else {
      assert.equal(removed, 0);
      assert.equal(result.compositeFontEntries.length, 7);
      assert.equal(result.compositeFontEntries[0].appliedFont.postscriptName, names[0]);
      assert.equal(result.compositeFontEntries[4].appliedFont.postscriptName, names[1]);
      assert.equal(result.compositeFontEntries[5].appliedFont.postscriptName, names[2]);
      assert.equal(result.compositeFontEntries[6].appliedFont.postscriptName, names[3]);
      assert.equal(result.compositeFontEntries[6].customCharacters, '!"#$%&\'()*+,-./¥');
    }
  }
}

for (const options of [{}, {exists: true}, {missing: true}, {writeFailure: true}, {renameFailure: true}]) illustrator(options);
for (const options of [{}, {exists: true}, {missing: true}, {unavailable: true}, {entryFailure: true}]) indesign(options);
console.log('PASS: Illustrator/InDesign registration, duplicate and missing-font guards, and failure rollback (mock Adobe APIs)');
