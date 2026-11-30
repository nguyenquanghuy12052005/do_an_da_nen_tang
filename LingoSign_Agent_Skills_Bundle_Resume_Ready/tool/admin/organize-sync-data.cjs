const path = require('node:path');

function projection(record) {
  const id = record.id;
  if (typeof id !== 'string' || !id || id.includes('/')) throw new Error('Invalid ID');
  const session = record.learning;
  if (session) {
    if (session.id !== id || !Array.isArray(session.targets) ||
        !Array.isArray(session.answers) || session.targets.length === 0 ||
        session.answers.length > session.targets.length) throw new Error('Invalid practice snapshot');
    const answers = session.answers.map((answer, index) => ({
      number: index + 1,
      target: answer.target,
      recognized: answer.predicted ?? null,
      result: answer.predicted == null ? 'Bỏ qua' :
        answer.predicted === answer.target ? 'Đúng' : 'Sai',
      confidence: answer.confidence ?? null,
      answeredAt: new Date(answer.at),
    }));
    return {
      collection: 'practiceSessions', id,
      fields: {
        startedAt: new Date(session.startedAt), targets: session.targets,
        questionCount: session.targets.length, answeredCount: answers.length,
        correctCount: answers.filter(answer => answer.result === 'Đúng').length,
        gradedCount: answers.filter(answer => answer.recognized != null).length,
        complete: answers.length === session.targets.length, answers,
      },
    };
  }
  if (typeof record.label !== 'string' || typeof record.signCode !== 'string') {
    throw new Error('Invalid recognition snapshot');
  }
  return {
    collection: 'recognitionHistory', id,
    fields: {
      confirmedAt: new Date(record.confirmedAt), signCode: record.signCode,
      label: record.label, deletedAt: record.deletedAt == null ? null : new Date(record.deletedAt),
    },
  };
}

function encode(value) {
  if (value === null) return {nullValue: null};
  if (value instanceof Date) return {timestampValue: value.toISOString()};
  if (Array.isArray(value)) return {arrayValue: {values: value.map(encode)}};
  if (typeof value === 'object' && value !== null) return {mapValue: {fields: encodeFields(value)}};
  if (typeof value === 'string') return {stringValue: value};
  if (typeof value === 'boolean') return {booleanValue: value};
  if (Number.isSafeInteger(value)) return {integerValue: String(value)};
  if (typeof value === 'number' && Number.isFinite(value)) return {doubleValue: value};
  throw new Error('Invalid field value');
}

function encodeFields(fields) {
  return Object.fromEntries(Object.entries(fields).map(([key, value]) => [key, encode(value)]));
}

function supersedes(view, previous) {
  if (!previous) return true;
  if (view.collection === 'practiceSessions') {
    return view.fields.answeredCount > Number(previous.answeredCount.integerValue);
  }
  const deletedAt = view.fields.deletedAt;
  const oldDelete = previous.deletedAt?.timestampValue;
  return deletedAt != null && (!oldDelete || deletedAt.getTime() > Date.parse(oldDelete));
}

async function main() {
  const [cliRoot, project, mode] = process.argv.slice(2);
  if (!cliRoot || !/^[a-z0-9-]+$/.test(project ?? '') || !['--dry-run', '--apply'].includes(mode)) {
    throw new Error('Usage: node organize-sync-data.cjs <firebase-tools directory> <project-id> <--dry-run|--apply>');
  }
  const auth = require(path.join(cliRoot, 'lib/auth.js'));
  const account = auth.getGlobalDefaultAccount();
  if (!account) throw new Error('Run firebase login first');
  const tokens = await auth.getAccessToken(account.tokens.refresh_token,
    ['https://www.googleapis.com/auth/cloud-platform']);
  const headers = {Authorization: 'Bearer ' + tokens.access_token, 'Content-Type': 'application/json'};
  const root = 'https://firestore.googleapis.com/v1/projects/' + project + '/databases/(default)/documents';
  async function* documents(collection, showMissing = false) {
    let pageToken;
    do {
      const url = new URL(root + '/' + collection);
      url.searchParams.set('pageSize', '100');
      if (showMissing) url.searchParams.set('showMissing', 'true');
      if (pageToken) url.searchParams.set('pageToken', pageToken);
      const response = await fetch(url, {headers, signal: AbortSignal.timeout(30000)});
      if (!response.ok) throw new Error('Cannot list Firestore documents: HTTP ' + response.status);
      const page = await response.json();
      yield* page.documents ?? [];
      pageToken = page.nextPageToken;
    } while (pageToken);
  }
  let sessions = 0, history = 0, events = 0, writes = 0, invalid = 0;
  for await (const user of documents('users', true)) {
    const userPath = 'users/' + encodeURIComponent(user.name.split('/').at(-1));
    const winners = new Map();
    for await (const event of documents(userPath + '/syncEvents')) {
      events++;
      try {
        const view = projection(JSON.parse(event.fields?.payload?.stringValue));
        const fields = encodeFields(view.fields);
        const key = view.collection + '/' + encodeURIComponent(view.id);
        if (supersedes(view, winners.get(key)?.fields)) winners.set(key, {view, fields});
      } catch {
        invalid++;
      }
    }
    for (const [key, {view, fields}] of winners) {
      if (view.collection === 'practiceSessions') sessions++;
      else history++;
      const endpoint = root + '/' + userPath + '/' + key;
      for (let attempt = 0; attempt < 3; attempt++) {
        const current = await fetch(endpoint, {headers, signal: AbortSignal.timeout(30000)});
        if (!current.ok && current.status !== 404) {
          throw new Error('Cannot read Firestore document: HTTP ' + current.status);
        }
        const existing = current.ok ? await current.json() : null;
        if (!supersedes(view, existing?.fields)) break;
        if (mode === '--dry-run') {
          writes++;
          break;
        }
        const url = new URL(endpoint);
        if (existing) url.searchParams.set('currentDocument.updateTime', existing.updateTime);
        else url.searchParams.set('currentDocument.exists', 'false');
        const result = await fetch(url, {
          method: 'PATCH', headers, body: JSON.stringify({fields}),
          signal: AbortSignal.timeout(30000),
        });
        if (result.ok) {
          writes++;
          break;
        }
        if (![409, 412].includes(result.status) || attempt === 2) {
          throw new Error('Cannot write Firestore document: HTTP ' + result.status);
        }
      }
    }
  }
  console.log(JSON.stringify({mode, events, sessions, history, writes, invalid}));
  if (invalid > 0) process.exitCode = 2;
}

module.exports = {projection, encodeFields, supersedes};
if (require.main === module) {
  main().catch(error => {console.error(error.message); process.exitCode = 1;});
}
