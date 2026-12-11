export type OfflineSaleRecord = {
  operationId: string;
  accountId: number;
  payload: Record<string, unknown>;
  createdAt: string;
  state: "pending" | "conflict";
  error?: string;
};

const DB_NAME = "oma-sales-offline-v1";
const STORE_NAME = "sales";

function openDatabase(): Promise<IDBDatabase> {
  if (typeof indexedDB === "undefined") {
    return Promise.reject(new Error("This browser does not support local offline sale storage."));
  }
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, 1);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(STORE_NAME)) {
        db.createObjectStore(STORE_NAME, { keyPath: "operationId" });
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error("Unable to open local sale storage."));
    request.onblocked = () => reject(new Error("Local sale storage is blocked by another open tab."));
  });
}

function transactionDone(transaction: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    transaction.oncomplete = () => resolve();
    transaction.onerror = () => reject(transaction.error || new Error("Local sale storage failed."));
    transaction.onabort = () => reject(transaction.error || new Error("Local sale storage was interrupted."));
  });
}

export async function enqueueOfflineSale(accountId: number, payload: Record<string, unknown>): Promise<void> {
  const operationId = String(payload.operation_id || "").trim();
  if (!accountId || !operationId) throw new Error("Offline sale requires the original staff account and a stable operation ID.");
  const db = await openDatabase();
  try {
    const transaction = db.transaction(STORE_NAME, "readwrite");
    transaction.objectStore(STORE_NAME).put({
      operationId,
      accountId,
      payload,
      createdAt: new Date().toISOString(),
      state: "pending",
    } satisfies OfflineSaleRecord);
    await transactionDone(transaction);
  } finally {
    db.close();
  }
}

export async function listOfflineSales(accountId: number): Promise<OfflineSaleRecord[]> {
  const db = await openDatabase();
  try {
    const transaction = db.transaction(STORE_NAME, "readonly");
    const request = transaction.objectStore(STORE_NAME).getAll();
    const records = await new Promise<OfflineSaleRecord[]>((resolve, reject) => {
      request.onsuccess = () => resolve((request.result as OfflineSaleRecord[]).filter(item => item.accountId === accountId));
      request.onerror = () => reject(request.error || new Error("Unable to read queued sales."));
    });
    return records.sort((a, b) => a.createdAt.localeCompare(b.createdAt));
  } finally {
    db.close();
  }
}

export async function removeOfflineSale(operationId: string): Promise<void> {
  const db = await openDatabase();
  try {
    const transaction = db.transaction(STORE_NAME, "readwrite");
    transaction.objectStore(STORE_NAME).delete(operationId);
    await transactionDone(transaction);
  } finally {
    db.close();
  }
}

export async function markOfflineSaleConflict(operationId: string, error: string): Promise<void> {
  const db = await openDatabase();
  try {
    const transaction = db.transaction(STORE_NAME, "readwrite");
    const store = transaction.objectStore(STORE_NAME);
    const request = store.get(operationId);
    request.onsuccess = () => {
      if (request.result) store.put({ ...request.result, state: "conflict", error });
    };
    await transactionDone(transaction);
  } finally {
    db.close();
  }
}
