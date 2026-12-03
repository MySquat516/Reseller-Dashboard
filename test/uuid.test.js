// UUID für Artikel und Bilder: Vergabe auf allen Anlege-Wegen, Nachtragen bei alten Datenbanken, Backups.
const { describe, test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Database = require('better-sqlite3');
const { startServer, png } = require('../testlib/harness');

// UUID v4 in Kleinbuchstaben: Version 4, Variante 8/9/a/b
const V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const assertUnique = (list, msg) => assert.equal(new Set(list).size, list.length, msg);
const restore = (srv, data, name) => srv.upload('/api/restore', 'backup', [{ name, data }]);

let s;
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rd-uuid-'));
before(async () => { s = await startServer(); });
after(async () => { await s.stop(); fs.rmSync(tmp, { recursive: true, force: true }); });

describe('Artikel anlegen', () => {
  beforeEach(() => s.reset());

  test('Ohne UUID: Server vergibt eine (v4), Antwort und Abruf stimmen überein', async () => {
    const r = await s.post('/api/items', { title: 'Jacke' });
    assert.equal(r.status, 201);
    assert.match(r.json.uuid, V4);
    const it = (await s.get('/api/items/' + r.json.id)).json;
    assert.equal(it.uuid, r.json.uuid);
    assert.equal((await s.get('/api/items')).json[0].uuid, r.json.uuid);
  });

  test('Viele Artikel: alle UUIDs gültig und verschieden', async () => {
    for (let i = 0; i < 40; i++) await s.item({ title: 'A' + i });
    const uuids = (await s.get('/api/items')).json.map(i => i.uuid);
    assert.ok(uuids.every(u => V4.test(u)), uuids.find(u => !V4.test(u)));
    assertUnique(uuids);
  });

  test('Mit UUID: wird klein geschrieben übernommen', async () => {
    const r = await s.post('/api/items', { title: 'Vom iPhone', uuid: 'A1B2C3D4-0000-4000-8000-00000000ABCD' });
    assert.equal(r.status, 201);
    assert.equal(r.json.uuid, 'a1b2c3d4-0000-4000-8000-00000000abcd');
    assert.equal((await s.get('/api/items/' + r.json.id)).json.uuid, 'a1b2c3d4-0000-4000-8000-00000000abcd');
  });

  test('uuid: null zählt als nicht angegeben', async () => {
    const r = await s.post('/api/items', { title: 'Null', uuid: null });
    assert.equal(r.status, 201);
    assert.match(r.json.uuid, V4);
  });

  test('Ungültige UUID: 400, es wird nichts angelegt', async () => {
    for (const uuid of ['', 'abc', 123, true, {}, ['a'], '{a1b2c3d4-0000-4000-8000-00000000abcd}',
      'a1b2c3d4-0000-4000-8000-00000000abc', 'a1b2c3d40000400080000000000abcd0', 'g1b2c3d4-0000-4000-8000-00000000abcd']) {
      const r = await s.post('/api/items', { title: 'X', uuid });
      assert.equal(r.status, 400, JSON.stringify(uuid));
      assert.equal(r.json.error, 'Ungültige UUID');
    }
    assert.equal((await s.get('/api/items')).json.length, 0);
  });

  test('Schon vergebene UUID: 409 mit der Nummer des vorhandenen Artikels, auch bei anderer Schreibweise', async () => {
    const uuid = '0f8fad5b-d9cb-469f-a165-70867728950e';
    const first = await s.post('/api/items', { title: 'Erster', uuid });
    for (const u of [uuid, uuid.toUpperCase()]) {
      const r = await s.post('/api/items', { title: 'Zweiter', uuid: u });
      assert.equal(r.status, 409, u);
      assert.equal(r.json.id, first.json.id);
      assert.match(r.json.error, /UUID gibt es schon/);
    }
    assert.deepEqual((await s.get('/api/items')).json.map(i => i.title), ['Erster']);
  });

  test('PUT ändert die UUID nie', async () => {
    const r = await s.post('/api/items', { title: 'Fest' });
    const put = await s.put('/api/items/' + r.json.id, { title: 'Geändert', uuid: '0f8fad5b-d9cb-469f-a165-70867728950e' });
    assert.equal(put.status, 200);
    const it = (await s.get('/api/items/' + r.json.id)).json;
    assert.equal(it.title, 'Geändert');
    assert.equal(it.uuid, r.json.uuid);
    // Nur eine UUID und sonst nichts: Keine Daten zum Ändern
    assert.equal((await s.put('/api/items/' + r.json.id, { uuid: '0f8fad5b-d9cb-469f-a165-70867728950e' })).status, 400);
  });
});

describe('Weitere Anlege-Wege', () => {
  beforeEach(() => s.reset());

  test('Kopie: neue UUID für Artikel und Fotos', async () => {
    const src = await s.post('/api/items', { title: 'Original' });
    await s.upload(`/api/items/${src.json.id}/images`, 'images', [{ name: 'a.png', data: png(1) }, { name: 'b.png', data: png(2) }]);
    const dup = await s.post(`/api/items/${src.json.id}/duplicate`, {});
    assert.equal(dup.status, 201);
    assert.match(dup.json.uuid, V4);
    assert.notEqual(dup.json.uuid, src.json.uuid);
    const a = (await s.get('/api/items/' + src.json.id)).json;
    const b = (await s.get('/api/items/' + dup.json.id)).json;
    assert.equal(b.uuid, dup.json.uuid);
    assert.equal(b.images.length, 2);
    assertUnique([...a.images, ...b.images].map(i => i.uuid), 'Fotos der Kopie haben eigene UUIDs');
  });

  test('CSV-Import: jeder Artikel bekommt eine eigene UUID', async () => {
    const r = await s.request('POST', '/api/import.csv', { body: 'Titel;Einkaufspreis\nHemd;3\nHose;4\nMütze;5\n', headers: { 'content-type': 'text/csv' } });
    assert.equal(r.status, 200, r.text);
    assert.equal(r.json.imported, 3);
    const uuids = (await s.get('/api/items')).json.map(i => i.uuid);
    assert.equal(uuids.length, 3);
    assert.ok(uuids.every(u => V4.test(u)));
    assertUnique(uuids);
  });

  test('Bild-Upload: Antwort und Abruf enthalten id, uuid und url je Bild', async () => {
    const id = await s.item({ title: 'Fotos' });
    const r = await s.upload(`/api/items/${id}/images`, 'images', [{ name: 'a.png', data: png(3) }, { name: 'b.png', data: png(4) }]);
    assert.equal(r.status, 201);
    assert.equal(r.json.images.length, 2);
    assert.deepEqual(r.json.images.map(i => i.id), r.json.ids, 'gleiche Reihenfolge wie ids');
    assert.ok(r.json.images.every(i => V4.test(i.uuid) && /^\/uploads\/[0-9a-f]{24}\.png$/.test(i.url)));
    assertUnique(r.json.images.map(i => i.uuid));
    const got = (await s.get('/api/items/' + id)).json.images;
    assert.deepEqual(got, r.json.images);
  });
});

describe('Bestehende Datenbanken und Backups', () => {
  // Datenbank im Stand vor den UUIDs (ohne uuid, carrier, tracking_number), mit zwei Artikeln und einem Bild
  function oldDb(file) {
    const d = new Database(file);
    d.exec(`
      CREATE TABLE items (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, description TEXT DEFAULT '', size TEXT DEFAULT '',
        category TEXT DEFAULT '', brand TEXT DEFAULT '', condition TEXT DEFAULT '', status TEXT NOT NULL DEFAULT 'lager',
        purchase_price REAL DEFAULT 0, purchase_date TEXT, listing_price REAL, listed_date TEXT, sold_price REAL, sold_date TEXT,
        platform TEXT DEFAULT '', buyer TEXT DEFAULT '', payment_method TEXT DEFAULT '', payment_status TEXT DEFAULT 'offen',
        fees REAL DEFAULT 0, shipping_cost REAL DEFAULT 0, notes TEXT DEFAULT '', created_at TEXT DEFAULT (datetime('now')));
      CREATE TABLE images (id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
        filename TEXT NOT NULL, position INTEGER DEFAULT 0);
      INSERT INTO items (title) VALUES ('Alt 1'), ('Alt 2');
      INSERT INTO images (item_id, filename, position) VALUES (1, 'aaaaaaaaaaaaaaaaaaaaaaaa.png', 1);
    `);
    d.close();
  }

  test('Beim Start bekommen vorhandene Artikel und Bilder eine UUID, die beim nächsten Start gleich bleibt', async () => {
    const dir = fs.mkdtempSync(path.join(tmp, 'start-'));
    oldDb(path.join(dir, 'reseller.db'));
    const t = await startServer({ dataDir: dir });
    let first;
    try {
      first = (await t.get('/api/items')).json;
      assert.equal(first.length, 2);
      assert.ok(first.every(i => V4.test(i.uuid)));
      assertUnique(first.map(i => i.uuid));
      const img = first.find(i => i.title === 'Alt 1').images[0];
      assert.match(img.uuid, V4);
      // Neuer Artikel nach dem Nachrüsten: Trigger greift
      const r = await t.post('/api/items', { title: 'Neu' });
      assert.match(r.json.uuid, V4);
    } finally { await t.stop({ keepData: true }); }
    const t2 = await startServer({ dataDir: dir });
    try {
      const again = (await t2.get('/api/items')).json;
      for (const it of first) assert.equal(again.find(i => i.id === it.id).uuid, it.uuid, it.title);
      assert.equal(again.find(i => i.title === 'Alt 1').images[0].uuid, first.find(i => i.title === 'Alt 1').images[0].uuid);
    } finally { await t2.stop(); }
  });

  test('Altes Backup ohne uuid-Spalte: eingespielte Artikel und Bilder bekommen UUIDs', async () => {
    const f = path.join(tmp, 'alt-ohne-uuid.db');
    oldDb(f);
    const t = await startServer();
    try {
      // Datei zum Bild, damit die Bildzeile übernommen wird
      fs.writeFileSync(path.join(t.dataDir, 'uploads', 'aaaaaaaaaaaaaaaaaaaaaaaa.png'), png(9));
      const r = await restore(t, fs.readFileSync(f), 'alt.db');
      assert.equal(r.status, 200, r.text);
      assert.equal(r.json.items, 2);
      assert.equal(r.json.images, 1);
      const items = (await t.get('/api/items')).json;
      assert.ok(items.every(i => V4.test(i.uuid)));
      assertUnique(items.map(i => i.uuid));
      assert.match(items.find(i => i.title === 'Alt 1').images[0].uuid, V4);
    } finally { await t.stop(); }
  });

  test('Neues Backup: UUIDs von Artikeln und Bildern bleiben beim Einspielen erhalten', async () => {
    const src = await startServer();
    const dst = await startServer();
    try {
      const id = await src.item({ title: 'Mit Foto' });
      await src.item({ title: 'Ohne Foto' });
      await src.upload(`/api/items/${id}/images`, 'images', [{ name: 'a.png', data: png(5) }]);
      const before = (await src.get('/api/items')).json;
      const zip = (await src.get('/api/backup')).buf;
      await dst.item({ title: 'Wird ersetzt' });
      const r = await restore(dst, zip, 'backup.zip');
      assert.equal(r.status, 200, r.text);
      const after = (await dst.get('/api/items')).json;
      const pick = list => list.map(i => ({ title: i.title, uuid: i.uuid, images: i.images.map(x => x.uuid) })).sort((a, b) => a.title.localeCompare(b.title));
      assert.deepEqual(pick(after), pick(before));
      // Danach angelegte Artikel bekommen weiter neue UUIDs
      const r2 = await dst.post('/api/items', { title: 'Danach' });
      assert.ok(!before.some(i => i.uuid === r2.json.uuid));
    } finally { await src.stop(); await dst.stop(); }
  });
});
