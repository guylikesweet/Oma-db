export type OfflineSaleRecord = {
  operationId: string;
  accountId: number;
  payload: Record<string, unknown>;
  createdAt: string;
  state: "pending" | "conflict";
  error?: string;
};

type EncryptedOfflineSale = {
  operationId: string;
  accountId: number;
  createdAt: string;
  encrypted: true;
  iv: ArrayBuffer;
  ciphertext: ArrayBuffer;
};

type StoredOfflineSale = EncryptedOfflineSale | OfflineSaleRecord;

const DB_NAME = "oma-sales-offline-v1";
const DB_VERSION = 3;
const STORE_NAME = "sales";
const KEY_STORE_NAME = "cryptoKeys";
const KEY_ID = "offline-sales-aes-gcm-v1";
let cachedKey: CryptoKey | null = null;

function openDatabase(): Promise<IDBDatabase> {
  if (typeof indexedDB === "undefined") {
    return Promise.reject(new Error("This browser does not support local offline sale storage."));
  }
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(STORE_NAME)) {
        db.createObjectStore(STORE_NAME, { keyPath: ["accountId", "operationId"] });
      } else {
        const current = request.transaction!.objectStore(STORE_NAME);
        const keyPath = current.keyPath;
        if (!Array.isArray(keyPath) || keyPath.join("|") !== "accountId|operationId") {
          const legacyRows: StoredOfflineSale[] = [];
          const cursor = current.openCursor();
          cursor.onsuccess = () => {
            const row = cursor.result;
            if (row) {
              legacyRows.push(row.value as StoredOfflineSale);
              row.continue();
              return;
            }
            db.deleteObjectStore(STORE_NAME);
            const upgraded = db.createObjectStore(STORE_NAME, { keyPath: ["accountId", "operationId"] });
            for (const legacy of legacyRows) upgraded.put(legacy);
          };
        }
      }
      if (!db.objectStoreNames.contains(KEY_STORE_NAME)) {
        db.createObjectStore(KEY_STORE_NAME, { keyPath: "id" });
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error("Unable to open local sale storage."));
    request.onblocked = () => reject(new Error("Local sale storage is blocked by another open tab."));
  });
}

function requestResult<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error("Local sale storage request failed."));
  });
}

function transactionDone(transaction: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    transaction.oncomplete = () => resolve();
    transaction.onerror = () => reject(transaction.error || new Error("Local sale storage failed."));
    transaction.onabort = () => reject(transaction.error || new Error("Local sale storage was interrupted."));
  });
}

async function encryptionKey(db: IDBDatabase): Promise<CryptoKey> {
  if (cachedKey) return cachedKey;
  const read = db.transaction(KEY_STORE_NAME, "readonly");
  const readDone = transactionDone(read);
  const saved = await requestResult(read.objectStore(KEY_STORE_NAME).get(KEY_ID)) as { id: string; key: CryptoKey } | undefined;
  await readDone;
  if (saved?.key) {
    cachedKey = saved.key;
    return saved.key;
  }

  if (!globalThis.crypto?.subtle) {
    throw new Error("Secure offline storage is unavailable in this browser. Use HTTPS or a supported browser.");
  }
  const generated = await crypto.subtle.generateKey(
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt", "decrypt"],
  );
  const write = db.transaction(KEY_STORE_NAME, "readwrite");
  const writeDone = transactionDone(write);
  write.objectStore(KEY_STORE_NAME).add({ id: KEY_ID, key: generated });
  try {
    await writeDone;
    cachedKey = generated;
    return generated;
  } catch {
    // Another tab may have created the non-exportable key concurrently.
    const retry = db.transaction(KEY_STORE_NAME, "readonly");
    const retryDone = transactionDone(retry);
    const winner = await requestResult(retry.objectStore(KEY_STORE_NAME).get(KEY_ID)) as { id: string; key: CryptoKey } | undefined;
    await retryDone;
    if (!winner?.key) throw new Error("Could not initialise secure offline storage.");
    cachedKey = winner.key;
    return winner.key;
  }
}

async function encryptRecord(db: IDBDatabase, record: OfflineSaleRecord): Promise<EncryptedOfflineSale> {
  const key = await encryptionKey(db);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plaintext = new TextEncoder().encode(JSON.stringify(record));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plaintext);
  return {
    operationId: record.operationId,
    accountId: record.accountId,
    createdAt: record.createdAt,
    encrypted: true,
    iv: iv.buffer,
    ciphertext,
  };
}

async function decryptRecord(db: IDBDatabase, stored: StoredOfflineSale): Promise<OfflineSaleRecord> {
  if (!("encrypted" in stored) || stored.encrypted !== true) {
    // Upgrade records written by v1: migrate them on first read and never
    // leave their customer or sale payload readable in IndexedDB.
    return stored as OfflineSaleRecord;
  }
  const key = await encryptionKey(db);
  const plaintext = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: new Uint8Array(stored.iv) },
    key,
    stored.ciphertext,
  );
  return JSON.parse(new TextDecoder().decode(plaintext)) as OfflineSaleRecord;
}

export async function enqueueOfflineSale(accountId: number, payload: Record<string, unknown>): Promise<void> {
  const operationId = String(payload.operation_id || "").trim();
  if (!accountId || !operationId) throw new Error("Offline sale requires the original staff account and a stable operation ID.");
  const db = await openDatabase();
  try {
    const record: OfflineSaleRecord = {
      operationId,
      accountId,
      payload,
      createdAt: new Date().toISOString(),
      state: "pending",
    };
    const encrypted = await encryptRecord(db, record);
    const transaction = db.transaction(STORE_NAME, "readwrite");
    const done = transactionDone(transaction);
    transaction.objectStore(STORE_NAME).put(encrypted);
    await done;
  } finally {
    db.close();
  }
}

export async function listOfflineSales(accountId: number): Promise<OfflineSaleRecord[]> {
  const db = await openDatabase();
  try {
    const transaction = db.transaction(STORE_NAME, "readonly");
    const done = transactionDone(transaction);
    const stored = await requestResult(transaction.objectStore(STORE_NAME).getAll()) as StoredOfflineSale[];
    await done;
    const matching = stored.filter(item => item.accountId === accountId);
    const records: OfflineSaleRecord[] = [];
    const migrations: EncryptedOfflineSale[] = [];
    for (const item of matching) {
      const record = await decryptRecord(db, item);
      records.push(record);
      if (!("encrypted" in item) || item.encrypted !== true) {
        migrations.push(await encryptRecord(db, record));
      }
    }
    if (migrations.length) {
      const migrate = db.transaction(STORE_NAME, "readwrite");
      const migrateDone = transactionDone(migrate);
      for (const item of migrations) migrate.objectStore(STORE_NAME).put(item);
      await migrateDone;
    }
    return records.sort((a, b) => a.createdAt.localeCompare(b.createdAt));
  } finally {
    db.close();
  }
}

export async function removeOfflineSale(accountId: number, operationId: string): Promise<void> {
  const db = await openDatabase();
  try {
    const transaction = db.transaction(STORE_NAME, "readwrite");
    const done = transactionDone(transaction);
    transaction.objectStore(STORE_NAME).delete([accountId, operationId]);
    await done;
  } finally {
    db.close();
  }
}

export async function markOfflineSaleConflict(accountId: number, operationId: string, error: string): Promise<void> {
  const db = await openDatabase();
  try {
    const read = db.transaction(STORE_NAME, "readonly");
    const readDone = transactionDone(read);
    const stored = await requestResult(read.objectStore(STORE_NAME).get([accountId, operationId])) as StoredOfflineSale | undefined;
    await readDone;
    if (!stored) return;
    const record = await decryptRecord(db, stored);
    record.state = "conflict";
    record.error = error;
    const encrypted = await encryptRecord(db, record);
    const write = db.transaction(STORE_NAME, "readwrite");
    const writeDone = transactionDone(write);
    write.objectStore(STORE_NAME).put(encrypted);
    await writeDone;
  } finally {
    db.close();
  }
}
