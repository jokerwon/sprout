import test from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";

const HERE = dirname(fileURLToPath(import.meta.url));
const SERVICE = join(HERE, "dist/main.js");
const TEST_DATABASE_URL = process.env.SPROUT_TEST_DATABASE_URL || process.env.TEST_DATABASE_URL;
const SKIP = TEST_DATABASE_URL
  ? false
  : "Set SPROUT_TEST_DATABASE_URL (or TEST_DATABASE_URL) to a disposable PostgreSQL database";
if (!TEST_DATABASE_URL && process.env.CI) {
  throw new Error("SPROUT_TEST_DATABASE_URL (or TEST_DATABASE_URL) is required in CI");
}
const REF = 800_000_000;
const uuid = () => randomUUID().toUpperCase();
const sha256 = (value) => createHash("sha256").update(value).digest("hex");

async function testDatabase() {
  const schema = `sprout_test_${randomUUID().replaceAll("-", "")}`;
  const url = new URL(TEST_DATABASE_URL);
  url.searchParams.set("options", `--search_path=${schema}`);
  const client = new pg.Client({ connectionString: TEST_DATABASE_URL });
  await client.connect();
  try {
    await client.query(`CREATE SCHEMA ${schema}`);
  } catch (error) {
    await client.end();
    throw error;
  }
  return {
    url: url.toString(),
    async clean() {
      try { await client.query(`DROP SCHEMA ${schema} CASCADE`); }
      finally { await client.end(); }
    },
  };
}

async function startService(databaseURL) {
  const child = spawn(process.execPath, [SERVICE], {
    env: {
      ...process.env,
      SPROUT_HOST: "127.0.0.1",
      SPROUT_PORT: "0",
      DATABASE_URL: databaseURL,
      SPROUT_DATABASE_URL: databaseURL,
    },
    stdio: ["ignore", "pipe", "pipe"],
  });
  const stop = async () => {
    if (child.exitCode !== null || child.signalCode !== null) return;
    const exited = new Promise((resolveExit) => child.once("exit", resolveExit));
    child.kill("SIGTERM");
    await exited;
  };
  let stderr = "";
  child.stderr.on("data", (chunk) => { stderr += chunk; });
  const url = await new Promise((resolveUrl, reject) => {
    let out = "";
    const timer = setTimeout(() => reject(new Error(`service did not start: ${stderr}`)), 10_000);
    child.stdout.on("data", (chunk) => {
      out += chunk;
      const match = out.match(/listening on (http:\/\/[^\s]+)/);
      if (match) {
        clearTimeout(timer);
        resolveUrl(match[1]);
      }
    });
    child.on("exit", (code) => {
      clearTimeout(timer);
      reject(new Error(`service exited with ${code}: ${stderr}`));
    });
  }).catch(async (error) => {
    await stop();
    throw error;
  });
  return { url, stop };
}

async function launch(t) {
  const database = await testDatabase();
  let service;
  t.after(async () => {
    try { await service?.stop(); }
    finally { await database.clean(); }
  });
  service = await startService(database.url);
  return {
    get url() { return service.url; },
    databaseURL: database.url,
    async restart() {
      await service.stop();
      service = await startService(database.url);
    },
  };
}

async function post(service, payload) {
  const response = await fetch(service.url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: typeof payload === "string" ? payload : JSON.stringify(payload),
  });
  return { status: response.status, body: await response.json() };
}

const ok = async (service, payload) => {
  const result = await post(service, payload);
  assert.equal(result.status, 200, JSON.stringify(result.body));
  return result.body;
};

const bottle = (id, value = 120, detail = "", note = "") => ({
  log: { id, kind: "奶瓶", date: REF + 100, value, detail, note, created: REF, timeZone: "Asia/Shanghai" },
});

const sleep = (id, end, note = "") => {
  const start = REF + 100;
  return {
    log: { id, kind: "睡眠", date: start, end, detail: "", note, created: REF, timeZone: "Asia/Shanghai" },
    timer: {
      id, start, end, startedAt: REF, endedAt: end + 10,
      startedBy: "alice", endedBy: "bob", revision: 0,
    },
  };
};

const activeTimer = (id) => ({
  timer: { id, start: REF + 100, startedAt: REF, startedBy: "alice", revision: 0 },
});

const cancelledTimer = (id) => ({
  timer: { id, start: REF + 100, startedAt: REF, endedAt: REF + 50, endedBy: "alice", revision: 0 },
});

async function createFamily(service, account = "alice", password = "pw") {
  return ok(service, {
    action: "create",
    account,
    password,
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
}

test("account, invite, membership and recovery lifecycle", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const created = await createFamily(service);
  assert.match(created.family, /^[0-9A-F-]{36}$/);
  assert.equal(created.owner, "alice");
  assert.equal(created.familyKind, "shared");
  assert.equal(created.personal, false);
  assert.deepEqual(created.members, ["alice"]);
  assert.deepEqual(created.profile, { nickname: "小芽", birthDate: REF - 1000 });
  assert.equal(created.child.nickname, "小芽");
  assert.equal(created.child.birthDate, REF - 1000);
  assert.match(created.child.id, /^[0-9A-F-]{36}$/);
  assert.ok(created.token);
  assert.ok(created.invite);
  assert.ok(created.recovery);

  assert.equal((await post(service, { action: "create", account: "alice", password: "bad", profile: created.profile })).status, 401);
  assert.equal((await post(service, { action: "login", account: "alice", password: "bad" })).status, 401);
  assert.equal((await post(service, { action: "login", account: "nobody", password: "pw" })).status, 401);
  const login = await ok(service, { action: "login", account: "alice", password: "pw" });
  assert.equal(login.family, created.family);
  assert.deepEqual(login.profile, created.profile);

  const resetAuth = await ok(service, { action: "authenticate", account: "alice", password: "pw" });
  assert.equal((await post(service, { action: "recover", account: "alice", recovery: "WRONG", password: "pw2" })).status, 401);
  await ok(service, { action: "recover", account: "alice", recovery: created.recovery.toLowerCase(), password: "pw2" });
  assert.equal((await post(service, { action: "pull", token: created.token })).status, 401);
  assert.equal((await post(service, { action: "authenticate", accountToken: resetAuth.accountToken })).status, 401);
  assert.equal((await post(service, { action: "login", account: "alice", password: "pw" })).status, 401);
  const relogin = await ok(service, { action: "login", account: "alice", password: "pw2" });

  const invited = await ok(service, { action: "invite", token: relogin.token, family: created.family });
  assert.ok(invited.invite);
  assert.equal((await post(service, { action: "join", account: "bob", password: "bpw", invite: created.invite })).status, 404);

  const joined = await ok(service, { action: "join", account: "bob", password: "bpw", invite: invited.invite });
  assert.equal(joined.family, created.family);
  assert.equal(joined.owner, "alice");
  assert.deepEqual(joined.members, ["alice", "bob"]);
  assert.deepEqual(joined.profile, created.profile);
  assert.ok(joined.recovery);
  assert.equal(joined.invite, undefined);

  assert.equal((await post(service, { action: "join", account: "carol", password: "cpw", invite: invited.invite })).status, 404);
  assert.equal((await post(service, { action: "invite", token: joined.token })).status, 403);
  assert.equal((await post(service, { action: "pull", token: joined.token, family: uuid() })).status, 403);
  assert.equal((await post(service, { action: "pull" })).status, 401);
  assert.equal((await post(service, { action: "pull", token: "deadbeef" })).status, 401);

  const bobPull = await ok(service, { action: "pull", token: joined.token, family: created.family, cursor: 0 });
  assert.deepEqual(bobPull.members, ["alice", "bob"]);

  await ok(service, { action: "remove", token: relogin.token, family: created.family, member: "bob" });
  assert.equal((await post(service, { action: "pull", token: joined.token })).status, 403);
  const bobPush = await post(service, {
    action: "push",
    token: joined.token,
    family: created.family,
    operation: { id: uuid(), recordID: uuid(), baseRevision: 0, item: bottle(uuid()) },
  });
  assert.equal(bobPush.status, 403);
  const afterRemove = await ok(service, { action: "pull", token: relogin.token });
  assert.deepEqual(afterRemove.members, ["alice"]);
  const bobLogin = await ok(service, { action: "login", account: "bob", password: "bpw" });
  assert.deepEqual(bobLogin, { account: "bob", families: [] });

  const reinvite = await ok(service, { action: "invite", token: relogin.token });
  const rejoined = await ok(service, { action: "join", account: "bob", password: "bpw", invite: reinvite.invite });
  assert.equal(rejoined.recovery, undefined);
  assert.deepEqual(rejoined.members, ["alice", "bob"]);
  assert.equal((await post(service, { action: "pull", token: joined.token })).status, 401);
  await ok(service, { action: "leave", token: rejoined.token });
  assert.equal((await post(service, { action: "pull", token: rejoined.token })).status, 403);
  assert.equal((await post(service, { action: "leave", token: relogin.token })).status, 403);

  await ok(service, { action: "close", token: relogin.token });
  assert.equal((await post(service, { action: "pull", token: relogin.token })).status, 403);
  assert.equal((await post(service, { action: "invite", token: relogin.token })).status, 403);
  const aliceLogin = await ok(service, { action: "login", account: "alice", password: "pw2" });
  assert.deepEqual(aliceLogin, { account: "alice", families: [] });
});

test("register creates account only and login without family returns account", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const registered = await ok(service, { action: "register", account: "dave", password: "dpw" });
  assert.equal(registered.account, "dave");
  assert.match(registered.accountToken, /^[0-9a-f]{64}$/);
  assert.match(registered.recovery, /^[0-9A-F]{16}$/);
  assert.deepEqual(Object.keys(registered).sort(), ["account", "accountToken", "recovery"]);
  assert.equal((await post(service, { action: "register", account: "dave", password: "other" })).status, 409);
  assert.equal((await post(service, { action: "register", account: "", password: "dpw" })).status, 400);
  assert.equal((await post(service, { action: "register", account: "eve", password: "" })).status, 400);

  const login = await ok(service, { action: "login", account: "dave", password: "dpw" });
  assert.deepEqual(login, { account: "dave", families: [] });
  assert.equal(login.token, undefined);
  assert.equal(login.family, undefined);
  assert.equal((await post(service, { action: "login", account: "dave", password: "bad" })).status, 401);

  // Registering an existing account created through family create stays a conflict.
  await createFamily(service, "alice");
  assert.equal((await post(service, { action: "register", account: "alice", password: "pw" })).status, 409);
});

test("sync revisions, cursors, idempotency, validation and tombstones", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const alice = await createFamily(service);
  const invite = await ok(service, { action: "invite", token: alice.token });
  const bob = await ok(service, { action: "join", account: "bob", password: "bpw", invite: invite.invite });

  const record = uuid();
  const op1 = uuid();
  const created = await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: op1.toLowerCase(), recordID: record.toLowerCase(), baseRevision: 0, item: bottle(record) },
  });
  assert.equal(created.current.operationID, op1);
  assert.equal(created.current.recordID, record);
  assert.equal(created.current.revision, 1);
  assert.equal(created.current.createdBy, "alice");
  assert.equal(created.current.updatedBy, "alice");
  assert.deepEqual(created.current.item, bottle(record));

  const retry = await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: op1, recordID: record, baseRevision: 0, item: bottle(record) },
  });
  assert.equal(retry.current.revision, 1);

  const stale = await ok(service, {
    action: "push",
    token: bob.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 0, item: bottle(record, 150) },
  });
  assert.equal(stale.current.revision, 1);
  assert.equal(stale.current.item.log.value, 120);

  const updated = await ok(service, {
    action: "push",
    token: bob.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 1, item: bottle(record, 150, "母乳", "备注") },
  });
  assert.equal(updated.current.revision, 2);
  assert.equal(updated.current.createdBy, "alice");
  assert.equal(updated.current.updatedBy, "bob");

  for (const [item, recordID] of [
    [bottle(record, 2500), record],
    [bottle(record, 12.5), record],
    [bottle(uuid(), 120), record],
    [{ log: { ...bottle(record).log, timeZone: "Mars/Base" } }, record],
    [{ log: { ...bottle(record).log, kind: "睡眠", end: REF + 50 } }, record],
    [{ log: { ...bottle(record).log, kind: "排便", value: 1 } }, record],
    [{ timer: { id: record, start: REF, startedAt: REF, end: REF + 10, revision: 0 } }, record],
    [{ log: { ...bottle(record).log, id: record }, timer: { id: record, start: REF, startedAt: REF, revision: 0 } }, record],
  ]) {
    const rejected = await post(service, {
      action: "push",
      token: alice.token,
      family: alice.family,
      operation: { id: uuid(), recordID, baseRevision: 2, item },
    });
    assert.equal(rejected.status, 400, JSON.stringify(rejected.body));
  }

  let pulled = await ok(service, { action: "pull", token: alice.token, family: alice.family, cursor: 0 });
  assert.equal(pulled.events.length, 2);
  assert.deepEqual(pulled.events.map((event) => event.revision), [1, 2]);
  const cursor = pulled.cursor;
  assert.ok(cursor > 0);
  const again = await ok(service, { action: "pull", token: alice.token, family: alice.family, cursor });
  assert.deepEqual(again.events, []);
  assert.equal(again.cursor, cursor);

  const deleted = await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 2, item: {} },
  });
  assert.equal(deleted.current.revision, 3);
  assert.deepEqual(deleted.current.item, {});

  const staleEdit = await ok(service, {
    action: "push",
    token: bob.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 2, item: bottle(record, 150, "母乳", "旧编辑") },
  });
  assert.equal(staleEdit.current.revision, 3);
  assert.deepEqual(staleEdit.current.item, {});

  const resurrect = await post(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 3, item: bottle(record, 150) },
  });
  assert.equal(resurrect.status, 409);

  const otherRecord = uuid();
  await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: otherRecord, baseRevision: 0, item: cancelledTimer(otherRecord) },
  });
  const increment = await ok(service, { action: "pull", token: bob.token, family: alice.family, cursor });
  assert.equal(increment.events.length, 2);
  assert.deepEqual(increment.events.map((event) => event.revision), [3, 1]);
  assert.equal(increment.events[1].item.timer.endedAt, REF + 50);
  assert.equal(increment.events[1].item.timer.end, undefined);
});

test("disputed concurrent timer end records alternative and resolves", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const alice = await createFamily(service);
  const invite = await ok(service, { action: "invite", token: alice.token });
  const bob = await ok(service, { action: "join", account: "bob", password: "bpw", invite: invite.invite });

  const record = uuid();
  const started = await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 0, item: activeTimer(record) },
  });
  assert.equal(started.current.revision, 1);

  const endA = REF + 1000;
  const endB = REF + 2000;
  const finishedA = await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 1, item: sleep(record, endA) },
  });
  assert.equal(finishedA.current.revision, 2);

  const lateB = await ok(service, {
    action: "push",
    token: bob.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 1, item: sleep(record, endB) },
  });
  assert.equal(lateB.current.revision, 2);
  assert.equal(lateB.current.item.timer.end, endA);

  const disputed = await ok(service, {
    action: "push",
    token: bob.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 2, item: sleep(record, endB), dispute: true },
  });
  assert.equal(disputed.current.revision, 3);
  assert.equal(disputed.current.item.timer.end, endA);
  assert.equal(disputed.current.alternative.author, "bob");
  assert.equal(disputed.current.alternative.item.timer.end, endB);
  assert.equal(disputed.current.createdBy, "alice");
  assert.equal(disputed.current.updatedBy, "bob");

  const stale = await ok(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 2, item: sleep(record, endA) },
  });
  assert.equal(stale.current.revision, 3);
  assert.equal(stale.current.alternative.item.timer.end, endB);

  const duplicateDispute = await post(service, {
    action: "push",
    token: alice.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 3, item: sleep(record, endA), dispute: true },
  });
  assert.equal(duplicateDispute.status, 409);

  const resolved = await ok(service, {
    action: "push",
    token: bob.token,
    family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 3, item: sleep(record, endB) },
  });
  assert.equal(resolved.current.revision, 4);
  assert.equal(resolved.current.item.timer.end, endB);
  assert.equal(resolved.current.alternative, undefined);

  const pulled = await ok(service, { action: "pull", token: alice.token, family: alice.family, cursor: 0 });
  assert.deepEqual(pulled.events.map((event) => event.revision), [1, 2, 3, 4]);
  assert.equal(pulled.events[2].alternative.item.timer.end, endB);
  assert.equal(pulled.events[3].alternative, undefined);
});

test("persists accounts, families, revisions and tokens across restart", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const created = await createFamily(service, "persist");
  const authenticated = await ok(service, { action: "authenticate", account: "persist", password: "pw" });
  const record = uuid();
  const pushed = await ok(service, {
    action: "push",
    token: created.token,
    family: created.family,
    operation: { id: uuid(), recordID: record, baseRevision: 0, item: bottle(record, 90) },
  });
  const firstCursor = (await ok(service, { action: "pull", token: created.token, family: created.family })).cursor;
  await service.restart();
  const stillAuthenticated = await ok(service, { action: "authenticate", accountToken: authenticated.accountToken });
  assert.equal(stillAuthenticated.account, "persist");
  const login = await ok(service, { action: "login", account: "persist", password: "pw" });
  assert.equal(login.family, created.family);
  assert.equal(login.recovery, undefined);
  const pulled = await ok(service, { action: "pull", token: created.token, family: created.family, cursor: 0 });
  assert.equal(pulled.events.length, 1);
  assert.equal(pulled.events[0].operationID, pushed.current.operationID);
  assert.equal(pulled.cursor, firstCursor);
  const update = await ok(service, {
    action: "push",
    token: created.token,
    family: created.family,
    operation: { id: uuid(), recordID: record, baseRevision: 1, item: bottle(record, 110) },
  });
  assert.equal(update.current.revision, 2);
});

test("rejects malformed requests and invalid input", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  assert.equal((await post(service, "{not json")).status, 400);
  assert.equal((await post(service, [])).status, 400);
  assert.equal((await post(service, { action: "nope" })).status, 400);
  assert.equal((await post(service, { action: "create", account: "", password: "pw" })).status, 400);
  assert.equal((await post(service, { action: "create", account: "a", password: "" })).status, 400);
  assert.equal((await post(service, {
    action: "create", account: "a", password: "pw", profile: { nickname: "x", birthDate: "2001" },
  })).status, 400);
  const health = await fetch(`${service.url}/health`);
  assert.equal(health.status, 200);
  assert.deepEqual(await health.json(), { status: "ok" });
  assert.equal((await fetch(service.url)).status, 405);
  const created = await createFamily(service, "validator");
  assert.equal((await post(service, {
    action: "pull", token: created.token, family: created.family, cursor: -1,
  })).status, 400);
  assert.equal((await post(service, {
    action: "push", token: created.token, family: created.family,
    operation: { id: uuid(), recordID: uuid(), baseRevision: 0, item: bottle(uuid()) },
  })).status, 400);
  const missing = uuid();
  assert.equal((await post(service, {
    action: "push", token: created.token, family: created.family,
    operation: { id: uuid(), recordID: missing, baseRevision: 1, item: bottle(missing) },
  })).status, 409);
  assert.equal((await post(service, {
    action: "remove", token: created.token, member: "validator",
  })).status, 400);
});

test("personal family hides invite and rejects joining", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const created = await ok(service, {
    action: "create",
    account: "solo",
    password: "pw",
    profile: { nickname: "小芽", birthDate: REF - 1000 },
    personal: true,
  });
  assert.equal(created.personal, true);
  assert.equal(created.invite, undefined);
  assert.deepEqual(created.members, ["solo"]);
  assert.ok(created.token);

  assert.equal((await post(service, { action: "invite", token: created.token })).status, 403);
  assert.equal((await post(service, { action: "join", account: "bob", password: "bpw", invite: "NOPE" })).status, 404);
  const login = await ok(service, { action: "login", account: "solo", password: "pw" });
  assert.equal(login.personal, true);
  assert.equal(login.familyKind, "personal");
  assert.equal(login.family, created.family);
  assert.equal(login.child.id, created.child.id);
  assert.equal(login.child.nickname, "小芽");
  const pulled = await ok(service, { action: "pull", token: created.token });
  assert.equal(pulled.personal, true);
  assert.equal(pulled.familyKind, "personal");
  assert.equal(pulled.child.id, created.child.id);
  assert.equal((await post(service, {
    action: "create", account: "solo", password: "pw", personal: true,
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  })).status, 409);

  const normal = await ok(service, {
    action: "create",
    account: "alice",
    password: "pw",
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
  assert.equal(normal.personal, false);
  assert.equal(normal.familyKind, "shared");
  assert.ok(normal.invite);
  assert.equal((await post(service, { action: "create", account: "bad", password: "pw", personal: "yes" })).status, 400);
});

test("personal and shared families coexist and login selects a usable current family", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const personal = await ok(service, {
    action: "create",
    account: "alice",
    password: "pw",
    personal: true,
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
  assert.equal(personal.familyKind, "personal");
  assert.equal(personal.invite, undefined);

  // Same user can create a shared family while already owning a personal family.
  const shared = await ok(service, {
    action: "create",
    account: "alice",
    password: "pw",
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
  assert.equal(shared.familyKind, "shared");
  assert.notEqual(shared.family, personal.family);
  assert.ok(shared.invite);
  assert.equal(shared.recovery, undefined);
  const sharedPull = await ok(service, { action: "pull", token: shared.token });
  assert.equal(sharedPull.familyKind, "shared");
  assert.deepEqual(sharedPull.members, ["alice"]);

  const aliceLogin = await ok(service, { action: "login", account: "alice", password: "pw" });
  assert.equal(aliceLogin.family, undefined);
  assert.equal(aliceLogin.token, undefined);
  assert.equal(aliceLogin.profile, undefined);
  assert.deepEqual(aliceLogin.families.map(({ id, kind }) => [id, kind]), [[personal.family, "personal"], [shared.family, "shared"]]);
  for (const [space, amount] of [[personal, 90], [shared, 150]]) {
    const record = uuid();
    const item = bottle(record, amount);
    await ok(service, { action: "push", token: space.token,
      operation: { id: uuid(), recordID: record, baseRevision: 0, item } });
    const selected = await ok(service, { action: "login", account: "alice", password: "pw", family: space.family });
    assert.equal(selected.family, space.family);
    assert.equal(selected.familyKind, space.familyKind);
    assert.deepEqual(selected.child, space.child);
    const restored = await ok(service, { action: "pull", token: selected.token, family: space.family });
    assert.deepEqual(restored.child, space.child);
    assert.deepEqual(restored.events.map((event) => event.item), [item]);
    assert.deepEqual((await ok(service, { action: "pull", token: space.token })).events, restored.events);
  }

  // A member of a shared family may join another shared family or create a personal family.
  const secondShared = await ok(service, {
    action: "create",
    account: "alice",
    password: "pw",
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
  const bobJoined = await ok(service, { action: "join", account: "bob", password: "bpw", invite: shared.invite });
  assert.equal(bobJoined.family, shared.family);
  assert.equal(bobJoined.familyKind, "shared");
  assert.equal(bobJoined.recovery !== undefined, true);
  assert.deepEqual(bobJoined.members, ["alice", "bob"]);
  assert.deepEqual(bobJoined.profile, { nickname: "小芽", birthDate: REF - 1000 });

  const bobPersonal = await ok(service, {
    action: "create",
    account: "bob",
    password: "bpw",
    personal: true,
    profile: { nickname: "豆豆", birthDate: REF - 500 },
  });
  assert.equal(bobPersonal.familyKind, "personal");
  assert.equal(bobPersonal.recovery, undefined);
  const bobLogin = await ok(service, { action: "login", account: "bob", password: "bpw" });
  assert.equal(bobLogin.family, undefined);
  assert.equal(bobLogin.token, undefined);
  assert.equal(bobLogin.profile, undefined);
  assert.deepEqual(new Set(bobLogin.families.map((family) => family.id)), new Set([shared.family, bobPersonal.family]));
  assert.equal((await post(service, { action: "login", account: "bob", password: "bpw", family: personal.family })).status, 403);

  // Leaving a shared family keeps the personal family usable.
  await ok(service, { action: "leave", token: bobJoined.token });
  assert.equal((await post(service, { action: "pull", token: bobJoined.token })).status, 403);
  const bobAfterLeave = await ok(service, { action: "login", account: "bob", password: "bpw" });
  assert.equal(bobAfterLeave.family, bobPersonal.family);
  assert.ok(bobAfterLeave.token);
  assert.deepEqual((await ok(service, { action: "pull", token: bobAfterLeave.token })).child, bobPersonal.child);
  assert.deepEqual(bobAfterLeave.families.map((family) => family.id), [bobPersonal.family]);
  assert.equal(secondShared.familyKind, "shared");
});

test("account sessions authenticate, store only digests and isolate family tokens", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const registered = await ok(service, { action: "register", account: "erin", password: "epw" });
  assert.equal(registered.account, "erin");

  const client = new pg.Client({ connectionString: service.databaseURL });
  await client.connect();
  try {
    const sessions = await client.query("SELECT * FROM account_sessions");
    assert.equal(sessions.rowCount, 1);
    assert.equal(sessions.rows[0].token_hash, sha256(registered.accountToken));
    assert.equal(Object.values(sessions.rows[0]).includes(registered.accountToken), false);
  } finally {
    await client.end();
  }

  const authPassword = await ok(service, { action: "authenticate", account: "erin", password: "epw" });
  assert.equal(authPassword.account, "erin");
  assert.ok(authPassword.accountToken);
  assert.notEqual(authPassword.accountToken, registered.accountToken);
  assert.deepEqual(authPassword.families, []);
  assert.equal(authPassword.token, undefined);
  assert.equal(authPassword.family, undefined);

  const authToken = await ok(service, { action: "authenticate", accountToken: registered.accountToken });
  assert.equal(authToken.account, "erin");
  assert.equal(authToken.accountToken, registered.accountToken);
  assert.deepEqual(authToken.families, []);
  assert.equal(authToken.token, undefined);
  assert.equal(authToken.family, undefined);
  assert.equal((await post(service, { action: "authenticate", account: "other", accountToken: registered.accountToken })).status, 401);
  assert.equal((await post(service, { action: "authenticate", accountToken: "deadbeef" })).status, 401);
  assert.equal((await post(service, { action: "authenticate", account: "erin", password: "bad" })).status, 401);

  const family = await ok(service, {
    action: "create",
    account: "erin",
    accountToken: registered.accountToken,
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
  assert.equal(family.familyKind, "shared");
  assert.equal(family.owner, "erin");
  assert.equal((await post(service, { action: "pull", token: registered.accountToken })).status, 401);
  assert.equal((await post(service, { action: "pull", token: authPassword.accountToken })).status, 401);
  assert.equal((await post(service, { action: "authenticate", accountToken: family.token })).status, 401);
  assert.equal((await post(service, { action: "logout" })).status, 400);
  assert.equal((await post(service, { action: "logout", account: "erin", accountToken: "deadbeef" })).status, 401);
  assert.equal((await post(service, { action: "logout", account: "other", accountToken: registered.accountToken })).status, 401);
  assert.equal((await ok(service, { action: "authenticate", accountToken: registered.accountToken })).account, "erin");

  await ok(service, { action: "logout", token: family.token });
  assert.equal((await post(service, { action: "pull", token: family.token })).status, 401);
  assert.equal((await ok(service, { action: "authenticate", accountToken: registered.accountToken })).account, "erin");

  const secondLogin = await ok(service, { action: "login", accountToken: registered.accountToken, family: family.family });
  assert.equal(secondLogin.family, family.family);
  await ok(service, { action: "logout", account: "erin", accountToken: registered.accountToken, token: secondLogin.token });
  assert.equal((await post(service, { action: "pull", token: secondLogin.token })).status, 401);
  assert.equal((await post(service, { action: "authenticate", accountToken: registered.accountToken })).status, 401);
  assert.equal((await ok(service, { action: "authenticate", account: "erin", password: "epw" })).account, "erin");
});

test("accountToken replaces password for login, create and join while password paths remain", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const owner = await ok(service, { action: "register", account: "owner", password: "opw" });
  const created = await ok(service, {
    action: "create",
    accountToken: owner.accountToken,
    profile: { nickname: "小芽", birthDate: REF - 1000 },
  });
  assert.equal(created.owner, "owner");
  const selected = await ok(service, { action: "login", accountToken: owner.accountToken, family: created.family });
  assert.equal(selected.family, created.family);
  assert.ok(selected.token);
  assert.equal((await post(service, { action: "login", account: "wrong", accountToken: owner.accountToken, family: created.family })).status, 401);
  assert.equal((await post(service, { action: "login", accountToken: "bad", family: created.family })).status, 401);

  const invite = await ok(service, { action: "invite", token: selected.token });
  const joiner = await ok(service, { action: "register", account: "joiner", password: "jpw" });
  const joinerPersonal = await ok(service, {
    action: "create",
    accountToken: joiner.accountToken,
    personal: true,
    profile: { nickname: "豆豆", birthDate: REF - 500 },
  });
  const joined = await ok(service, { action: "join", accountToken: joiner.accountToken, invite: invite.invite });
  assert.equal(joined.family, created.family);
  assert.equal(joined.owner, "owner");
  assert.equal(joined.recovery, undefined);
  assert.deepEqual(joined.members, ["owner", "joiner"]);

  const multi = await ok(service, { action: "login", accountToken: joiner.accountToken });
  assert.equal(multi.family, undefined);
  assert.equal(multi.token, undefined);
  assert.deepEqual(new Set(multi.families.map((family) => family.id)), new Set([created.family, joinerPersonal.family]));
  const selectedShared = await ok(service, { action: "login", accountToken: joiner.accountToken, family: created.family });
  assert.equal(selectedShared.family, created.family);

  await ok(service, { action: "recover", account: "owner", recovery: owner.recovery, password: "newopw" });
  assert.equal((await post(service, { action: "authenticate", accountToken: owner.accountToken })).status, 401);
  assert.equal((await post(service, { action: "pull", token: selected.token })).status, 401);
  assert.equal((await post(service, { action: "login", account: "owner", password: "opw", family: created.family })).status, 401);
  assert.equal((await ok(service, { action: "authenticate", accountToken: joiner.accountToken })).account, "joiner");
  assert.deepEqual((await ok(service, { action: "pull", token: joined.token })).familyKind, "shared");
  const relogin = await ok(service, { action: "login", account: "owner", password: "newopw", family: created.family });
  assert.equal(relogin.family, created.family);
});

test("previewInvite is unauthenticated, read-only and leaks no child data", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const alice = await createFamily(service, "alice");
  const preview = await ok(service, { action: "previewInvite", invite: alice.invite.toLowerCase() });
  assert.deepEqual(preview, { owner: "alice" });
  assert.equal((await post(service, { action: "previewInvite", invite: "NOPE" })).status, 404);
  assert.equal((await post(service, { action: "previewInvite" })).status, 400);

  const regenerated = await ok(service, { action: "invite", token: alice.token });
  assert.notEqual(regenerated.invite, alice.invite);
  assert.equal((await post(service, { action: "previewInvite", invite: alice.invite })).status, 404);
  assert.deepEqual(await ok(service, { action: "previewInvite", invite: regenerated.invite }), { owner: "alice" });

  const bob = await ok(service, { action: "join", account: "bob", password: "bpw", invite: regenerated.invite });
  assert.equal(bob.owner, "alice");
  assert.equal((await post(service, { action: "previewInvite", invite: regenerated.invite })).status, 404);
  assert.equal((await post(service, { action: "join", account: "carol", password: "cpw", invite: regenerated.invite })).status, 404);
});

test("non-member and cross-family session checks reject access", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const alice = await createFamily(service, "alice");
  const bob = await ok(service, {
    action: "create",
    account: "bob",
    password: "bpw",
    personal: true,
    profile: { nickname: "豆豆", birthDate: REF - 500 },
  });

  // A valid session is bound to its own family.
  assert.equal((await post(service, { action: "pull", token: bob.token, family: alice.family })).status, 403);
  assert.equal((await post(service, { action: "push", token: bob.token, family: alice.family,
    operation: { id: uuid(), recordID: uuid(), baseRevision: 0, item: bottle(uuid()) } })).status, 403);
  assert.equal((await post(service, { action: "pull", token: alice.token, account: "bob" })).status, 401);

  // Removed members lose both read and write access.
  const invite = await ok(service, { action: "invite", token: alice.token });
  const carol = await ok(service, { action: "join", account: "carol", password: "cpw", invite: invite.invite });
  const record = uuid();
  await ok(service, { action: "push", token: carol.token, family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 0, item: bottle(record) } });
  await ok(service, { action: "remove", token: alice.token, member: "carol" });
  assert.equal((await post(service, { action: "pull", token: carol.token })).status, 403);
  assert.equal((await post(service, { action: "push", token: carol.token, family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 1, item: bottle(record, 150) } })).status, 403);
  const carolLogin = await ok(service, { action: "login", account: "carol", password: "cpw" });
  assert.deepEqual(carolLogin, { account: "carol", families: [] });

  // A session from another family cannot be used to read or write this family.
  const bobRecord = uuid();
  assert.equal((await post(service, { action: "push", token: bob.token,
    operation: { id: uuid(), recordID: bobRecord, baseRevision: 0, item: bottle(bobRecord) } })).status, 200);
  assert.equal((await post(service, { action: "pull", token: bob.token, family: alice.family })).status, 403);
  assert.equal((await post(service, { action: "pull", token: alice.token, family: bob.family })).status, 403);
});

test("normalized tables store children, memberships, sessions, invites and care record projection", { skip: SKIP }, async (t) => {
  const service = await launch(t);
  const alice = await createFamily(service, "alice");
  const record = uuid();
  await ok(service, { action: "push", token: alice.token, family: alice.family,
    operation: { id: uuid(), recordID: record, baseRevision: 0, item: bottle(record, 120, "母乳", "备注") } });

  const client = new pg.Client({ connectionString: service.databaseURL });
  await client.connect();
  try {
    const user = await client.query("SELECT id, username FROM users WHERE username = 'alice'");
    assert.equal(user.rowCount, 1);
    const family = await client.query("SELECT id, kind, owner_id, closed_at FROM families");
    assert.equal(family.rowCount, 1);
    assert.equal(family.rows[0].kind, "shared");
    assert.equal(family.rows[0].closed_at, null);
    const child = await client.query("SELECT id, family_id, nickname, birth_date FROM children");
    assert.equal(child.rowCount, 1);
    assert.equal(child.rows[0].nickname, "小芽");
    assert.equal(child.rows[0].birth_date, REF - 1000);
    const member = await client.query("SELECT role, removed_at FROM family_members");
    assert.equal(member.rowCount, 1);
    assert.equal(member.rows[0].role, "owner");
    const session = await client.query("SELECT family_id, revoked_at FROM family_sessions");
    assert.equal(session.rowCount, 1);
    assert.equal(session.rows[0].revoked_at, null);
    const invite = await client.query("SELECT consumed_at FROM family_invites");
    assert.equal(invite.rowCount, 1);
    assert.equal(invite.rows[0].consumed_at, null);
    const projection = await client.query(
      `SELECT id, child_id, kind, occurred_at, value, detail, note, time_zone, revision, deleted_at
       FROM care_records`,
    );
    assert.equal(projection.rowCount, 1);
    assert.equal(projection.rows[0].child_id, child.rows[0].id);
    assert.equal(projection.rows[0].kind, "奶瓶");
    assert.equal(projection.rows[0].occurred_at, REF + 100);
    assert.equal(projection.rows[0].value, 120);
    assert.equal(projection.rows[0].detail, "母乳");
    assert.equal(projection.rows[0].note, "备注");
    assert.equal(projection.rows[0].time_zone, "Asia/Shanghai");
    assert.equal(projection.rows[0].revision, 1);
    assert.equal(projection.rows[0].deleted_at, null);
    const revision = await client.query("SELECT family_id, child_id, record_id, item, revision FROM care_record_revisions");
    assert.equal(revision.rowCount, 1);
    assert.equal(revision.rows[0].revision, 1);
    assert.equal(revision.rows[0].item.log.value, 120);
  } finally {
    await client.end();
  }
});
