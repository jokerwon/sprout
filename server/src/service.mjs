// Sprout 家庭共享同步业务逻辑。HTTP 生命周期由 NestJS 管理，数据访问由 Prisma 管理。
// 环境变量：SPROUT_HOST（默认 127.0.0.1）、SPROUT_PORT（默认 8787，0 表示随机端口）、
//          DATABASE_URL 或 SPROUT_DATABASE_URL（PostgreSQL 连接串，必填，例如
//          postgresql://user:password@host:5432/sprout）。
import { createHash, randomBytes, randomUUID, scryptSync, timingSafeEqual } from "node:crypto";

const MAX_BODY = 1_000_000;
let database;

function normalize(value) {
  if (typeof value === "bigint") return Number(value);
  if (Array.isArray(value)) return value.map(normalize);
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, normalize(item)]));
  return value;
}

function queryClient(client, text, params = []) {
  const keyword = text.trimStart().split(/\s+/, 1)[0].toUpperCase();
  const reads = keyword === "SELECT" || keyword === "WITH" || /\bRETURNING\b/i.test(text);
  if (reads) {
    return client.$queryRawUnsafe(text, ...params).then((rows) => ({ rows: rows.map(normalize) }));
  }
  return client.$executeRawUnsafe(text, ...params).then((rowCount) => ({ rows: [], rowCount }));
}

function configureDatabase(client) {
  database = client;
}

async function initializeDatabase(client = database) {
  if (!client) throw new Error("database is not configured");
  for (const statement of SCHEMA_SQL.split(/;\s*(?=CREATE)/)) {
    if (statement.trim()) await client.$executeRawUnsafe(statement);
  }
}

async function closeDatabase() {
  if (database) await database.$disconnect();
}

const SCHEMA_SQL = `
  CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY,
    username TEXT NOT NULL UNIQUE,
    password_salt TEXT NOT NULL,
    password_hash TEXT NOT NULL,
    recovery_hash TEXT NOT NULL,
    created_at BIGINT NOT NULL,
    updated_at BIGINT NOT NULL
  );
  CREATE TABLE IF NOT EXISTS families (
    id UUID PRIMARY KEY,
    kind TEXT NOT NULL CHECK (kind IN ('personal', 'shared')),
    owner_id UUID NOT NULL REFERENCES users(id),
    closed_at BIGINT,
    created_at BIGINT NOT NULL,
    updated_at BIGINT NOT NULL
  );
  CREATE UNIQUE INDEX IF NOT EXISTS families_one_active_personal
    ON families(owner_id) WHERE kind = 'personal' AND closed_at IS NULL;
  CREATE TABLE IF NOT EXISTS family_members (
    family_id UUID NOT NULL REFERENCES families(id),
    user_id UUID NOT NULL REFERENCES users(id),
    role TEXT NOT NULL CHECK (role IN ('owner', 'member')),
    joined_at BIGINT NOT NULL,
    removed_at BIGINT,
    PRIMARY KEY (family_id, user_id)
  );
  CREATE INDEX IF NOT EXISTS family_members_user_active
    ON family_members(user_id) WHERE removed_at IS NULL;
  CREATE TABLE IF NOT EXISTS children (
    id UUID PRIMARY KEY,
    family_id UUID NOT NULL REFERENCES families(id),
    nickname TEXT NOT NULL,
    birth_date DOUBLE PRECISION NOT NULL,
    created_at BIGINT NOT NULL,
    updated_at BIGINT NOT NULL,
    UNIQUE (family_id, id)
  );
  CREATE INDEX IF NOT EXISTS children_family ON children(family_id, created_at, id);
  CREATE TABLE IF NOT EXISTS care_records (
    id UUID PRIMARY KEY,
    child_id UUID NOT NULL REFERENCES children(id),
    kind TEXT,
    occurred_at DOUBLE PRECISION,
    ended_at DOUBLE PRECISION,
    value DOUBLE PRECISION,
    detail TEXT,
    note TEXT,
    time_zone TEXT,
    created_by UUID NOT NULL REFERENCES users(id),
    created_at BIGINT NOT NULL,
    updated_at BIGINT NOT NULL,
    revision INTEGER NOT NULL,
    deleted_at BIGINT,
    UNIQUE (child_id, id)
  );
  CREATE INDEX IF NOT EXISTS care_records_child ON care_records(child_id, occurred_at);
  CREATE TABLE IF NOT EXISTS care_record_revisions (
    seq BIGSERIAL PRIMARY KEY,
    family_id UUID NOT NULL REFERENCES families(id),
    child_id UUID NOT NULL REFERENCES children(id),
    record_id UUID NOT NULL,
    operation_id UUID NOT NULL UNIQUE,
    revision INTEGER NOT NULL,
    item JSONB NOT NULL,
    alternative JSONB,
    created_by UUID NOT NULL REFERENCES users(id),
    created_at BIGINT NOT NULL,
    UNIQUE(family_id, record_id, revision),
    FOREIGN KEY (family_id, child_id) REFERENCES children(family_id, id),
    FOREIGN KEY (child_id, record_id) REFERENCES care_records(child_id, id)
  );
  CREATE INDEX IF NOT EXISTS care_record_revisions_family_seq ON care_record_revisions(family_id, seq);
  CREATE INDEX IF NOT EXISTS care_record_revisions_record
    ON care_record_revisions(family_id, record_id, revision DESC);
  CREATE TABLE IF NOT EXISTS account_sessions (
    token_hash TEXT PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id),
    revoked_at BIGINT,
    created_at BIGINT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS account_sessions_user ON account_sessions(user_id);
  CREATE TABLE IF NOT EXISTS family_sessions (
    token_hash TEXT PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id),
    family_id UUID NOT NULL REFERENCES families(id),
    revoked_at BIGINT,
    created_at BIGINT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS family_sessions_user ON family_sessions(user_id, family_id);
  CREATE TABLE IF NOT EXISTS family_invites (
    id UUID PRIMARY KEY,
    family_id UUID NOT NULL REFERENCES families(id),
    code_hash TEXT NOT NULL UNIQUE,
    created_by UUID NOT NULL REFERENCES users(id),
    expires_at BIGINT,
    consumed_at BIGINT,
    created_at BIGINT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS family_invites_family ON family_invites(family_id);
`;

async function run(db, text, params) {
  return queryClient(db, text, params);
}

async function get(db, text, params) {
  return (await run(db, text, params)).rows[0];
}

async function all(db, text, params) {
  return (await run(db, text, params)).rows;
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KINDS = new Set(["奶瓶", "亲喂", "排便", "睡眠", "体重"]);
const BOTTLE_DETAILS = new Set(["", "母乳", "配方奶", "混合"]);
const NURSE_DETAILS = new Set(["", "左侧", "右侧", "双侧"]);
const TIMEZONES = new Map();

const fail = (status, message) => Object.assign(new Error(message), { status });
const bad = (message) => fail(400, message);

const sha256 = (value) => createHash("sha256").update(value).digest("hex");
const now = () => Date.now();
const wireUuid = (value) => String(value).toUpperCase();
const sameUuid = (left, right) => wireUuid(left) === wireUuid(right);
const parseJson = (value) => (typeof value === "string" ? JSON.parse(value) : value);

function uuid(value, name) {
  if (typeof value !== "string" || !UUID_RE.test(value)) throw bad(`${name} must be a UUID`);
  return value.toUpperCase();
}

function finite(value, name) {
  if (typeof value !== "number" || !Number.isFinite(value)) throw bad(`${name} must be a finite number`);
  return value;
}

function integer(value, name, min = 0) {
  if (!Number.isInteger(value) || value < min) throw bad(`${name} must be an integer >= ${min}`);
  return value;
}

function text(value, name, { nonEmpty = false } = {}) {
  if (typeof value !== "string" || (nonEmpty && value.length === 0)) throw bad(`${name} must be a string`);
  return value;
}

function optionalText(value, name) {
  return value == null ? null : text(value, name);
}

function validTimeZone(tz) {
  if (TIMEZONES.has(tz)) return;
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: tz });
  } catch {
    throw bad("item.log.timeZone is invalid");
  }
  TIMEZONES.set(tz, true);
}

function validateProfile(profile) {
  if (!profile || typeof profile !== "object" || Array.isArray(profile)) throw bad("profile must be an object");
  const nickname = text(profile.nickname, "profile.nickname").trim();
  if (!nickname || Array.from(nickname).length > 30) throw bad("profile.nickname must be 1 to 30 characters");
  return { nickname, birthDate: finite(profile.birthDate, "profile.birthDate") };
}

function validateLog(raw, recordID) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw bad("item.log must be an object");
  if (uuid(raw.id, "item.log.id") !== recordID) throw bad("item.log.id must equal recordID");
  if (!KINDS.has(raw.kind)) throw bad("item.log.kind is invalid");
  const kind = raw.kind;
  const date = finite(raw.date, "item.log.date");
  const created = finite(raw.created, "item.log.created");
  const timeZone = text(raw.timeZone, "item.log.timeZone", { nonEmpty: true });
  validTimeZone(timeZone);
  const detail = text(raw.detail, "item.log.detail");
  const note = text(raw.note, "item.log.note");
  const end = raw.end == null ? null : finite(raw.end, "item.log.end");
  const value = raw.value == null ? null : finite(raw.value, "item.log.value");

  if (kind !== "睡眠" && end != null) throw bad("item.log.end is only valid for sleep");
  switch (kind) {
    case "睡眠":
      if (value != null) throw bad("sleep log cannot have a value");
      if (detail !== "") throw bad("sleep log cannot have detail");
      if (end == null || !(end > date)) throw bad("sleep log requires end > date");
      break;
    case "排便":
      if (value != null) throw bad("stool log cannot have a value");
      break;
    case "体重":
      if (value == null || value <= 0 || value > 100 || Math.round(value * 100) / 100 !== value)
        throw bad("weight value is invalid");
      if (detail !== "") throw bad("weight log cannot have detail");
      break;
    case "奶瓶":
      if (value == null || !Number.isInteger(value) || value <= 0 || value > 2000)
        throw bad("bottle value is invalid");
      if (!BOTTLE_DETAILS.has(detail)) throw bad("bottle detail is invalid");
      break;
    case "亲喂":
      if (value == null || !Number.isInteger(value) || value <= 0 || value > 1440)
        throw bad("nurse value is invalid");
      if (!NURSE_DETAILS.has(detail)) throw bad("nurse detail is invalid");
      break;
  }
  const log = { id: recordID, kind, date };
  if (end != null) log.end = end;
  if (value != null) log.value = value;
  Object.assign(log, { detail, note, created, timeZone });
  return log;
}

function validateTimer(raw, recordID) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw bad("item.timer must be an object");
  if (uuid(raw.id, "item.timer.id") !== recordID) throw bad("item.timer.id must equal recordID");
  const start = finite(raw.start, "item.timer.start");
  const startedAt = finite(raw.startedAt, "item.timer.startedAt");
  const end = raw.end == null ? null : finite(raw.end, "item.timer.end");
  const endedAt = raw.endedAt == null ? null : finite(raw.endedAt, "item.timer.endedAt");
  const startedBy = optionalText(raw.startedBy, "item.timer.startedBy");
  const endedBy = optionalText(raw.endedBy, "item.timer.endedBy");
  const revision = raw.revision == null ? 0 : integer(raw.revision, "item.timer.revision", 0);
  if (end != null && endedAt == null) throw bad("item.timer with end requires endedAt");
  if (end != null && !(end > start)) throw bad("item.timer end must be after start");
  const timer = { id: recordID, start, startedAt };
  if (end != null) timer.end = end;
  if (endedAt != null) timer.endedAt = endedAt;
  if (startedBy != null) timer.startedBy = startedBy;
  if (endedBy != null) timer.endedBy = endedBy;
  timer.revision = revision;
  return timer;
}

function validateItem(raw, recordID) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw bad("item must be an object");
  const log = raw.log == null ? null : validateLog(raw.log, recordID);
  const timer = raw.timer == null ? null : validateTimer(raw.timer, recordID);
  if (timer?.end != null && !log) throw bad("completed timer requires its sleep log");
  if (log && timer) {
    if (log.kind !== "睡眠" || log.date !== timer.start || log.end !== timer.end)
      throw bad("item.log and item.timer must describe the same sleep");
  }
  const item = {};
  if (log) item.log = log;
  if (timer) item.timer = timer;
  return item;
}

const isDeleted = (item) => !item.log && !item.timer;

function validateOperation(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw bad("operation must be an object");
  const id = uuid(raw.id, "operation.id");
  const recordID = uuid(raw.recordID, "operation.recordID");
  const baseRevision = integer(raw.baseRevision, "operation.baseRevision", 0);
  if (raw.dispute !== undefined && typeof raw.dispute !== "boolean") throw bad("operation.dispute must be a boolean");
  const item = validateItem(raw.item, recordID);
  return { id, recordID, baseRevision, item, dispute: raw.dispute === true };
}

function requireAccount(value) {
  if (typeof value !== "string" || value.trim().length === 0 || value.length > 128)
    throw bad("account must be a non-empty string");
  return value;
}

function requirePassword(value) {
  if (typeof value !== "string" || value.length === 0 || value.length > 1024)
    throw bad("password must be a non-empty string");
  return value;
}

function hashPassword(password, salt) {
  return scryptSync(password, salt, 32).toString("hex");
}

async function createAccount(db, account, password) {
  const id = randomUUID();
  const salt = randomBytes(16);
  const recovery = randomBytes(8).toString("hex").toUpperCase();
  const timestamp = now();
  await run(
    db,
    `INSERT INTO users(id, username, password_salt, password_hash, recovery_hash, created_at, updated_at)
     VALUES($1,$2,$3,$4,$5,$6,$6)`,
    [id, account, salt.toString("hex"), hashPassword(password, salt), sha256(recovery), timestamp],
  );
  return { id, recovery };
}

async function getAccount(db, account) {
  return get(db, "SELECT * FROM users WHERE username = $1", [account]);
}

function verifyPassword(row, password) {
  const attempt = Buffer.from(hashPassword(password, Buffer.from(row.password_salt, "hex")), "hex");
  const expected = Buffer.from(row.password_hash, "hex");
  return attempt.length === expected.length && timingSafeEqual(attempt, expected);
}

function equalHash(expectedHex, candidate) {
  const expected = Buffer.from(expectedHex, "hex");
  const actual = Buffer.from(sha256(candidate), "hex");
  return expected.length === actual.length && timingSafeEqual(expected, actual);
}

async function issueToken(db, userId, familyId) {
  // Each device keeps its own session. Signing in on another device does not revoke it.
  const token = randomBytes(32).toString("hex");
  await run(
    db,
    "INSERT INTO family_sessions(token_hash, user_id, family_id, revoked_at, created_at) VALUES($1,$2,$3,NULL,$4)",
    [sha256(token), userId, familyId, now()],
  );
  return token;
}

async function issueAccountToken(db, userId) {
  // Account sessions live in their own table with their own token namespace, separate from family sessions.
  const token = randomBytes(32).toString("hex");
  await run(
    db,
    "INSERT INTO account_sessions(token_hash, user_id, revoked_at, created_at) VALUES($1,$2,NULL,$3)",
    [sha256(token), userId, now()],
  );
  return token;
}

function optionalAccount(value) {
  return value == null || value === "" ? null : requireAccount(value);
}

function requireInvite(value) {
  return text(value, "invite", { nonEmpty: true }).trim().toUpperCase();
}

async function accountSessionRow(db, accountToken) {
  if (typeof accountToken !== "string" || accountToken.length === 0)
    throw fail(401, "invalid account token");
  const row = await get(
    db,
    `SELECT s.user_id, s.revoked_at, u.username AS account
     FROM account_sessions s JOIN users u ON u.id = s.user_id
     WHERE s.token_hash = $1`,
    [sha256(accountToken)],
  );
  if (!row || row.revoked_at != null) throw fail(401, "invalid account token");
  return row;
}

async function accountIdentity(db, req) {
  if (req.accountToken != null) {
    const row = await accountSessionRow(db, req.accountToken);
    const account = optionalAccount(req.account);
    if (account != null && account !== row.account) throw fail(401, "account mismatch");
    return { userId: row.user_id, account: row.account };
  }
  const account = requireAccount(req.account);
  const password = requirePassword(req.password);
  const row = await getAccount(db, account);
  if (!row || !verifyPassword(row, password)) throw fail(401, "invalid credentials");
  return { userId: row.id, account };
}

async function accountForFamilyAction(db, req) {
  if (req.accountToken != null) {
    const row = await accountSessionRow(db, req.accountToken);
    const account = optionalAccount(req.account);
    if (account != null && account !== row.account) throw fail(401, "account mismatch");
    return { userId: row.user_id, recovery: undefined };
  }
  const account = requireAccount(req.account);
  const password = requirePassword(req.password);
  const existing = await getAccount(db, account);
  if (existing) {
    if (!verifyPassword(existing, password)) throw fail(401, "invalid credentials");
    return { userId: existing.id, recovery: undefined };
  }
  const { id, recovery } = await createAccount(db, account, password);
  return { userId: id, recovery };
}

async function familyChoicesOf(db, userId) {
  return (await activeFamiliesOf(db, userId)).map((family) => ({
    id: wireUuid(family.id),
    kind: family.kind,
    owner: family.owner,
    nickname: family.nickname,
  }));
}

async function getFamily(db, familyId) {
  return get(
    db,
    "SELECT f.*, u.username AS owner FROM families f JOIN users u ON u.id = f.owner_id WHERE f.id = $1",
    [familyId],
  );
}

async function activeFamiliesOf(db, userId) {
  return all(
    db,
    `SELECT f.id, f.kind, u.username AS owner,
            (SELECT c.nickname FROM children c WHERE c.family_id = f.id ORDER BY c.created_at, c.id LIMIT 1) AS nickname
     FROM family_members m
     JOIN families f ON f.id = m.family_id
     JOIN users u ON u.id = f.owner_id
     WHERE m.user_id = $1 AND m.removed_at IS NULL AND f.closed_at IS NULL
     ORDER BY CASE WHEN f.kind = 'personal' THEN 0 ELSE 1 END,
              m.joined_at DESC, f.created_at DESC`,
    [userId],
  );
}

async function membersOf(db, familyId) {
  return (
    await all(
      db,
      `SELECT u.username FROM family_members m JOIN users u ON u.id = m.user_id
       WHERE m.family_id = $1 AND m.removed_at IS NULL
       ORDER BY CASE WHEN m.role = 'owner' THEN 0 ELSE 1 END, m.joined_at ASC, u.username ASC`,
      [familyId],
    )
  ).map((row) => row.username);
}

async function getFamilyChild(db, familyId) {
  return get(db, "SELECT * FROM children WHERE family_id = $1 ORDER BY created_at ASC, id ASC LIMIT 1", [
    familyId,
  ]);
}

function profileOf(child) {
  if (!child || child.nickname == null || child.birth_date == null) return null;
  return { nickname: child.nickname, birthDate: child.birth_date };
}

function childPayload(child) {
  const profile = profileOf(child);
  return profile ? { id: wireUuid(child.id), nickname: profile.nickname, birthDate: profile.birthDate } : null;
}

async function familyResponse(db, token, familyId, { invite, recovery, account, families } = {}) {
  const family = await getFamily(db, familyId);
  const child = await getFamilyChild(db, familyId);
  const response = {
    token,
    family: wireUuid(family.id),
    familyKind: family.kind,
    owner: family.owner,
    members: await membersOf(db, familyId),
    profile: profileOf(child),
    child: childPayload(child),
    personal: family.kind === "personal",
  };
  if (account !== undefined) response.account = account;
  if (families !== undefined) response.families = families;
  if (invite) response.invite = invite;
  if (recovery) response.recovery = recovery;
  return response;
}

async function createInvite(db, familyId, createdBy) {
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = randomBytes(8).toString("hex").toUpperCase();
    const hash = sha256(code);
    if (!(await get(db, "SELECT 1 FROM family_invites WHERE code_hash = $1", [hash]))) {
      await run(
        db,
        `INSERT INTO family_invites(id, family_id, code_hash, created_by, expires_at, consumed_at, created_at)
         VALUES($1,$2,$3,$4,NULL,NULL,$5)`,
        [randomUUID(), familyId, hash, createdBy, now()],
      );
      return code;
    }
  }
  throw new Error("could not allocate invite code");
}

async function invalidateInvites(db, familyId) {
  await run(db, "DELETE FROM family_invites WHERE family_id = $1 AND consumed_at IS NULL", [familyId]);
}

async function transaction(fn) {
  return database.$transaction((client) => fn(client));
}

async function authenticate(db, req) {
  if (typeof req.token !== "string" || req.token.length === 0) throw fail(401, "missing token");
  const row = await get(
    db,
    `SELECT s.user_id, s.family_id, s.revoked_at AS session_revoked_at,
            u.username AS account, f.kind, f.owner_id, f.closed_at,
            owner_u.username AS owner
     FROM family_sessions s
     JOIN users u ON u.id = s.user_id
     JOIN families f ON f.id = s.family_id
     JOIN users owner_u ON owner_u.id = f.owner_id
     WHERE s.token_hash = $1`,
    [sha256(req.token)],
  );
  if (!row) throw fail(401, "invalid token");
  if (req.account != null && req.account !== row.account) throw fail(401, "account mismatch");
  if (req.family != null) {
    if (typeof req.family !== "string") throw bad("family must be a string");
    if (req.family.toUpperCase() !== wireUuid(row.family_id)) throw fail(403, "token does not belong to family");
  }
  if (row.closed_at != null) throw fail(403, "family is closed");
  if (row.session_revoked_at != null) throw fail(401, "invalid token");
  const member = await get(
    db,
    "SELECT role FROM family_members WHERE family_id = $1 AND user_id = $2 AND removed_at IS NULL",
    [row.family_id, row.user_id],
  );
  if (!member) throw fail(403, "membership is inactive");
  return {
    account: row.account,
    userId: row.user_id,
    familyId: wireUuid(row.family_id),
    familyKind: row.kind,
    personal: row.kind === "personal",
    owner: row.owner,
    ownerId: row.owner_id,
    role: member.role,
  };
}

const REVISION_SELECT = `
  SELECT r.seq, r.family_id, r.child_id, r.record_id, r.operation_id, r.revision,
         r.item, r.alternative, r.created_by, r.created_at,
         actor.username AS actor, creator.username AS record_creator
  FROM care_record_revisions r
  JOIN users actor ON actor.id = r.created_by
  LEFT JOIN care_records rec ON rec.id = r.record_id
  LEFT JOIN users creator ON creator.id = rec.created_by
`;

function rowToRevision(row) {
  const revision = {
    operationID: wireUuid(row.operation_id),
    recordID: wireUuid(row.record_id),
    revision: row.revision,
    item: parseJson(row.item),
    createdBy: row.record_creator ?? row.actor,
    updatedBy: row.actor,
  };
  if (row.alternative != null) revision.alternative = parseJson(row.alternative);
  return revision;
}

function projectionOf(item) {
  if (item.log) {
    const log = item.log;
    return {
      kind: log.kind,
      occurredAt: log.date,
      endedAt: log.end ?? null,
      value: log.value ?? null,
      detail: log.detail,
      note: log.note,
      timeZone: log.timeZone,
    };
  }
  if (item.timer) {
    const timer = item.timer;
    return {
      kind: "睡眠",
      occurredAt: timer.start,
      endedAt: timer.end ?? null,
      value: null,
      detail: "",
      note: "",
      timeZone: null,
    };
  }
  return null;
}

async function handleCreate(req) {
  const profile = validateProfile(req.child ?? req.profile);
  if (req.personal !== undefined && typeof req.personal !== "boolean") throw bad("personal must be a boolean");
  const personal = req.personal === true;
  return transaction(async (db) => {
    const { userId, recovery } = await accountForFamilyAction(db, req);
    if (personal) {
      const owned = await get(
        db,
        "SELECT 1 FROM families WHERE owner_id = $1 AND kind = 'personal' AND closed_at IS NULL",
        [userId],
      );
      if (owned) throw fail(409, "account already has a personal family");
    }
    const familyId = randomUUID();
    const timestamp = now();
    const kind = personal ? "personal" : "shared";
    await run(
      db,
      "INSERT INTO families(id, kind, owner_id, closed_at, created_at, updated_at) VALUES($1,$2,$3,NULL,$4,$4)",
      [familyId, kind, userId, timestamp],
    );
    await run(
      db,
      "INSERT INTO family_members(family_id, user_id, role, joined_at, removed_at) VALUES($1,$2,'owner',$3,NULL)",
      [familyId, userId, timestamp],
    );
    await run(
      db,
      `INSERT INTO children(id, family_id, nickname, birth_date, created_at, updated_at)
       VALUES($1,$2,$3,$4,$5,$5)`,
      [randomUUID(), familyId, profile.nickname, profile.birthDate, timestamp],
    );
    const invite = personal ? undefined : await createInvite(db, familyId, userId);
    const token = await issueToken(db, userId, familyId);
    return familyResponse(db, token, familyId, { invite, recovery });
  });
}

async function handleJoin(req) {
  const invite = requireInvite(req.invite);
  return transaction(async (db) => {
    const row = await get(
      db,
      `SELECT i.id, i.family_id, i.consumed_at, i.expires_at, f.kind, f.closed_at
       FROM family_invites i JOIN families f ON f.id = i.family_id
       WHERE i.code_hash = $1
       FOR UPDATE OF i`,
      [sha256(invite)],
    );
    const timestamp = now();
    if (
      !row ||
      row.closed_at != null ||
      row.consumed_at != null ||
      (row.expires_at != null && row.expires_at <= timestamp)
    ) {
      throw fail(404, "invalid invite");
    }
    if (row.kind === "personal") throw fail(403, "personal family cannot be joined");
    const { userId, recovery } = await accountForFamilyAction(db, req);
    const active = await get(
      db,
      "SELECT 1 FROM family_members WHERE family_id = $1 AND user_id = $2 AND removed_at IS NULL",
      [row.family_id, userId],
    );
    if (active) throw fail(409, "account is already in this family");
    const consumed = await run(
      db,
      "UPDATE family_invites SET consumed_at = $1 WHERE id = $2 AND consumed_at IS NULL",
      [timestamp, row.id],
    );
    if (consumed.rowCount !== 1) throw fail(404, "invalid invite");
    await invalidateInvites(db, row.family_id);
    await run(
      db,
      "UPDATE family_sessions SET revoked_at = $1 WHERE user_id = $2 AND family_id = $3 AND revoked_at IS NULL",
      [timestamp, userId, row.family_id],
    );
    await run(
      db,
      `INSERT INTO family_members(family_id, user_id, role, joined_at, removed_at)
       VALUES($1,$2,'member',$3,NULL)
       ON CONFLICT(family_id, user_id) DO UPDATE
       SET role = 'member', joined_at = EXCLUDED.joined_at, removed_at = NULL`,
      [row.family_id, userId, timestamp],
    );
    const token = await issueToken(db, userId, row.family_id);
    return familyResponse(db, token, row.family_id, { recovery });
  });
}

async function handleRegister(req) {
  const account = requireAccount(req.account);
  const password = requirePassword(req.password);
  return transaction(async (db) => {
    if (await getAccount(db, account)) throw fail(409, "account already exists");
    const { id, recovery } = await createAccount(db, account, password);
    const accountToken = await issueAccountToken(db, id);
    return { account, accountToken, recovery };
  });
}

async function handleAuthenticate(req) {
  return transaction(async (db) => {
    const { userId, account } = await accountIdentity(db, req);
    return {
      account,
      accountToken: req.accountToken ?? await issueAccountToken(db, userId),
      families: await familyChoicesOf(db, userId),
    };
  });
}

async function handleLogin(req) {
  const selectedFamily = req.family == null ? null : uuid(req.family, "family");
  return transaction(async (db) => {
    const { userId, account } = await accountIdentity(db, req);
    const active = await activeFamiliesOf(db, userId);
    const families = active.map((family) => ({
      id: wireUuid(family.id),
      kind: family.kind,
      owner: family.owner,
      nickname: family.nickname,
    }));
    if (!selectedFamily && active.length !== 1) return { account, families };
    const current = selectedFamily
      ? active.find((family) => sameUuid(family.id, selectedFamily))
      : active[0];
    if (!current) throw fail(403, "account is not a member of that family");
    const token = await issueToken(db, userId, current.id);
    return familyResponse(db, token, current.id, { account, families });
  });
}

async function handlePreviewInvite(req) {
  const invite = requireInvite(req.invite);
  return transaction(async (db) => {
    const row = await get(
      db,
      `SELECT i.consumed_at, i.expires_at, f.kind, f.closed_at, owner.username AS owner
       FROM family_invites i
       JOIN families f ON f.id = i.family_id
       JOIN users owner ON owner.id = f.owner_id
       WHERE i.code_hash = $1`,
      [sha256(invite)],
    );
    const timestamp = now();
    if (
      !row ||
      row.closed_at != null ||
      row.consumed_at != null ||
      (row.expires_at != null && row.expires_at <= timestamp)
    ) {
      throw fail(404, "invalid invite");
    }
    if (row.kind === "personal") throw fail(403, "personal family cannot be joined");
    return { owner: row.owner };
  });
}

async function handleLogout(req) {
  const accountToken = req.accountToken;
  const familyToken = req.token;
  if (accountToken == null && familyToken == null) throw bad("accountToken or token is required");
  const account = optionalAccount(req.account);
  return transaction(async (db) => {
    const timestamp = now();
    let userId = null;
    if (accountToken != null) {
      if (typeof accountToken !== "string" || accountToken.length === 0)
        throw fail(401, "invalid account token");
      const hash = sha256(accountToken);
      const row = await get(
        db,
        `SELECT s.user_id, s.revoked_at, u.username AS account
         FROM account_sessions s JOIN users u ON u.id = s.user_id
         WHERE s.token_hash = $1`,
        [hash],
      );
      if (!row) throw fail(401, "invalid account token");
      if (account != null && account !== row.account) throw fail(401, "account mismatch");
      userId = row.user_id;
      if (row.revoked_at == null) {
        await run(db, "UPDATE account_sessions SET revoked_at = $1 WHERE token_hash = $2 AND revoked_at IS NULL", [
          timestamp,
          hash,
        ]);
      }
    }
    if (familyToken != null) {
      if (typeof familyToken !== "string" || familyToken.length === 0) throw fail(401, "invalid token");
      const hash = sha256(familyToken);
      const row = await get(
        db,
        `SELECT s.user_id, s.revoked_at, u.username AS account
         FROM family_sessions s JOIN users u ON u.id = s.user_id
         WHERE s.token_hash = $1`,
        [hash],
      );
      if (!row) throw fail(401, "invalid token");
      if (account != null && account !== row.account) throw fail(401, "account mismatch");
      if (userId != null && row.user_id !== userId) throw fail(401, "account mismatch");
      if (row.revoked_at == null) {
        await run(db, "UPDATE family_sessions SET revoked_at = $1 WHERE token_hash = $2 AND revoked_at IS NULL", [
          timestamp,
          hash,
        ]);
      }
    }
    return {};
  });
}

async function handleRecover(req) {
  const account = requireAccount(req.account);
  const recovery = text(req.recovery, "recovery", { nonEmpty: true }).trim().toUpperCase();
  const password = requirePassword(req.password);
  return transaction(async (db) => {
    const row = await getAccount(db, account);
    if (!row || !equalHash(row.recovery_hash, recovery)) throw fail(401, "invalid credentials");
    const salt = randomBytes(16);
    const timestamp = now();
    await run(db, "UPDATE users SET password_salt = $1, password_hash = $2, updated_at = $3 WHERE id = $4", [
      salt.toString("hex"),
      hashPassword(password, salt),
      timestamp,
      row.id,
    ]);
    await run(db, "UPDATE family_sessions SET revoked_at = $1 WHERE user_id = $2 AND revoked_at IS NULL", [
      timestamp,
      row.id,
    ]);
    await run(db, "UPDATE account_sessions SET revoked_at = $1 WHERE user_id = $2 AND revoked_at IS NULL", [
      timestamp,
      row.id,
    ]);
    return {};
  });
}

function requireOwner(ctx) {
  if (ctx.role !== "owner" || ctx.owner !== ctx.account) throw fail(403, "only the owner can do this");
}

async function handleInvite(req) {
  return transaction(async (db) => {
    const ctx = await authenticate(db, req);
    requireOwner(ctx);
    if (ctx.personal) throw fail(403, "personal family cannot invite");
    await invalidateInvites(db, ctx.familyId);
    const invite = await createInvite(db, ctx.familyId, ctx.userId);
    return { invite };
  });
}

async function handleRemove(req) {
  return transaction(async (db) => {
    const ctx = await authenticate(db, req);
    requireOwner(ctx);
    const member = text(req.member, "member", { nonEmpty: true });
    if (member === ctx.owner) throw bad("owner cannot be removed");
    const row = await get(
      db,
      `SELECT m.user_id, m.role FROM family_members m JOIN users u ON u.id = m.user_id
       WHERE m.family_id = $1 AND u.username = $2 AND m.removed_at IS NULL`,
      [ctx.familyId, member],
    );
    if (!row) throw fail(404, "member not found");
    if (row.role === "owner") throw bad("owner cannot be removed");
    await run(
      db,
      "UPDATE family_members SET removed_at = $1 WHERE family_id = $2 AND user_id = $3 AND removed_at IS NULL",
      [now(), ctx.familyId, row.user_id],
    );
    await invalidateInvites(db, ctx.familyId);
    return {};
  });
}

async function handleLeave(req) {
  return transaction(async (db) => {
    const ctx = await authenticate(db, req);
    if (ctx.role === "owner" || ctx.owner === ctx.account) throw fail(403, "owner must close the family");
    await run(
      db,
      "UPDATE family_members SET removed_at = $1 WHERE family_id = $2 AND user_id = $3 AND removed_at IS NULL",
      [now(), ctx.familyId, ctx.userId],
    );
    return {};
  });
}

async function handleClose(req) {
  return transaction(async (db) => {
    const ctx = await authenticate(db, req);
    requireOwner(ctx);
    const timestamp = now();
    await run(db, "UPDATE families SET closed_at = $1, updated_at = $1 WHERE id = $2", [
      timestamp,
      ctx.familyId,
    ]);
    await run(db, "UPDATE family_members SET removed_at = $1 WHERE family_id = $2 AND removed_at IS NULL", [
      timestamp,
      ctx.familyId,
    ]);
    await run(db, "UPDATE family_sessions SET revoked_at = $1 WHERE family_id = $2 AND revoked_at IS NULL", [
      timestamp,
      ctx.familyId,
    ]);
    await invalidateInvites(db, ctx.familyId);
    return {};
  });
}

async function handlePull(req) {
  return transaction(async (db) => {
    const ctx = await authenticate(db, req);
    const cursor = req.cursor == null ? 0 : integer(req.cursor, "cursor", 0);
    const rows = await all(
      db,
      `${REVISION_SELECT} WHERE r.family_id = $1 AND r.seq > $2 ORDER BY r.seq ASC`,
      [ctx.familyId, cursor],
    );
    const events = rows.map(rowToRevision);
    const child = await getFamilyChild(db, ctx.familyId);
    return {
      events,
      cursor: rows.length ? rows[rows.length - 1].seq : cursor,
      owner: ctx.owner,
      members: await membersOf(db, ctx.familyId),
      profile: profileOf(child),
      child: childPayload(child),
      personal: ctx.personal,
      familyKind: ctx.familyKind,
    };
  });
}

async function handlePush(req) {
  return transaction(async (db) => {
    const ctx = await authenticate(db, req);
    const op = validateOperation(req.operation);
    const child = await getFamilyChild(db, ctx.familyId);
    if (!child) throw fail(409, "family has no child");
    const priorOp = await get(db, `${REVISION_SELECT} WHERE r.operation_id = $1`, [op.id]);
    if (priorOp) {
      if (!sameUuid(priorOp.family_id, ctx.familyId)) throw fail(409, "operation belongs to another family");
      if (!sameUuid(priorOp.record_id, op.recordID)) throw bad("operation.id was used for another record");
      return { current: rowToRevision(priorOp) };
    }
    const currentRow = await get(
      db,
      `${REVISION_SELECT} WHERE r.family_id = $1 AND r.record_id = $2 ORDER BY r.revision DESC LIMIT 1`,
      [ctx.familyId, op.recordID],
    );
    const current = currentRow ? rowToRevision(currentRow) : null;
    if (current) {
      if (op.baseRevision !== current.revision) return { current };
    } else if (op.baseRevision !== 0) {
      throw fail(409, "record has no revision to update");
    }

    let item = op.item;
    let alternative = null;
    if (op.dispute) {
      if (!current) throw fail(409, "dispute requires an existing revision");
      if (current.alternative) throw fail(409, "alternative already exists");
      if (isDeleted(current.item)) throw fail(409, "record is deleted");
      item = current.item;
      alternative = { item: op.item, author: ctx.account };
    } else if (current && isDeleted(current.item) && !isDeleted(op.item)) {
      throw fail(409, "deleted record cannot be resurrected");
    }

    const revision = current ? current.revision + 1 : 1;
    const timestamp = now();
    const deleted = isDeleted(item);
    const projection = projectionOf(item);
    const existingRecord = await get(db, "SELECT * FROM care_records WHERE id = $1 FOR UPDATE", [op.recordID]);
    if (existingRecord) {
      if (!sameUuid(existingRecord.child_id, child.id)) throw fail(409, "record belongs to another family");
      const deletedAt = deleted ? existingRecord.deleted_at ?? timestamp : existingRecord.deleted_at;
      await run(
        db,
        `UPDATE care_records SET
           kind = $1, occurred_at = $2, ended_at = $3, value = $4, detail = $5, note = $6,
           time_zone = $7, updated_at = $8, revision = $9, deleted_at = $10
         WHERE id = $11`,
        [
          projection?.kind ?? existingRecord.kind,
          projection?.occurredAt ?? existingRecord.occurred_at,
          projection ? projection.endedAt : existingRecord.ended_at,
          projection ? projection.value : existingRecord.value,
          projection ? projection.detail : existingRecord.detail,
          projection ? projection.note : existingRecord.note,
          projection ? projection.timeZone : existingRecord.time_zone,
          timestamp,
          revision,
          deletedAt,
          op.recordID,
        ],
      );
    } else {
      await run(
        db,
        `INSERT INTO care_records(
           id, child_id, kind, occurred_at, ended_at, value, detail, note, time_zone,
           created_by, created_at, updated_at, revision, deleted_at)
         VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
        [
          op.recordID,
          child.id,
          projection?.kind ?? null,
          projection?.occurredAt ?? null,
          projection?.endedAt ?? null,
          projection?.value ?? null,
          projection?.detail ?? null,
          projection?.note ?? null,
          projection?.timeZone ?? null,
          ctx.userId,
          timestamp,
          timestamp,
          revision,
          deleted ? timestamp : null,
        ],
      );
    }
    await run(
      db,
      `INSERT INTO care_record_revisions(
         family_id, child_id, record_id, operation_id, revision, item, alternative, created_by, created_at)
       VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
      [
        ctx.familyId,
        child.id,
        op.recordID,
        op.id,
        revision,
        JSON.stringify(item),
        alternative ? JSON.stringify(alternative) : null,
        ctx.userId,
        timestamp,
      ],
    );
    return { current: rowToRevision(await get(db, `${REVISION_SELECT} WHERE r.operation_id = $1`, [op.id])) };
  });
}

const ACTIONS = {
  create: handleCreate,
  join: handleJoin,
  register: handleRegister,
  authenticate: handleAuthenticate,
  login: handleLogin,
  previewInvite: handlePreviewInvite,
  logout: handleLogout,
  recover: handleRecover,
  invite: handleInvite,
  remove: handleRemove,
  leave: handleLeave,
  close: handleClose,
  pull: handlePull,
  push: handlePush,
};

function send(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(payload),
  });
  res.end(payload);
}

function readBody(req) {
  return new Promise((resolveBody, rejectBody) => {
    const chunks = [];
    let size = 0;
    let done = false;
    req.on("data", (chunk) => {
      if (done) return;
      size += chunk.length;
      if (size > MAX_BODY) {
        done = true;
        rejectBody(fail(413, "request body too large"));
        req.resume();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => { if (!done) resolveBody(Buffer.concat(chunks).toString("utf8")); });
    req.on("error", (error) => { if (!done) rejectBody(error); });
  });
}

async function healthCheck() {
  await queryClient(database, "SELECT 1");
  return { status: "ok" };
}

async function handleRequest(req, res) {
  const pathname = new URL(req.url || "/", "http://localhost").pathname;
  if (req.method === "GET" && pathname === "/health") {
    try {
      return send(res, 200, await healthCheck());
    } catch {
      return send(res, 503, { status: "unhealthy" });
    }
  }
  if (req.method !== "POST") {
    res.writeHead(405, { Allow: "POST", "Content-Type": "application/json; charset=utf-8" });
    res.end(JSON.stringify({ error: "POST required" }));
    return;
  }
  let request;
  try {
    request = JSON.parse(await readBody(req));
  } catch (error) {
    if (error?.status) return send(res, error.status, { error: error.message });
    return send(res, 400, { error: "invalid JSON" });
  }
  if (!request || typeof request !== "object" || Array.isArray(request)) {
    return send(res, 400, { error: "request must be a JSON object" });
  }
  const action = request.action;
  if (typeof action !== "string" || !Object.hasOwn(ACTIONS, action)) {
    return send(res, 400, { error: "unknown action" });
  }
  try {
    return send(res, 200, await dispatch(request));
  } catch (error) {
    if (error?.status) return send(res, error.status, { error: error.message });
    throw error;
  }
}

export {
  ACTIONS,
  configureDatabase,
  closeDatabase,
  handleRequest,
  healthCheck,
  initializeDatabase,
  dispatch as dispatchAction,
};

let queue = Promise.resolve();
// ponytail: retain the legacy single-process action mutex so push conflict ordering, invite consumption
// and personal-family creation stay deterministic; PostgreSQL transactions are still authoritative and
// each transaction callback receives its own client.
function exclusive(fn) {
  const result = queue.then(() => fn());
  queue = result.catch(() => {});
  return result;
}

async function dispatch(request) {
  const action = request?.action;
  if (typeof action !== "string" || !Object.hasOwn(ACTIONS, action)) throw bad("unknown action");
  return exclusive(() => ACTIONS[action](request));
}