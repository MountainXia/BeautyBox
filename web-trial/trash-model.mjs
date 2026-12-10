const day = 86400000;
const retention = 7 * day;
const fail = (error) => ({ ok: false, error });

function deadline(record) {
  const stored = Date.parse(record.purgeAt || '');
  return Number.isFinite(stored) ? stored : Date.parse(record.deletedAt) + retention;
}

function mark(record, now, markers = {}) {
  const deletedAt = new Date(now).toISOString();
  Object.assign(record, { deletedAt, updatedAt: deletedAt,
    purgeAt: new Date(now + retention).toISOString(), ...markers });
}

function clear(record, now) {
  Object.assign(record, { deletedAt: null, purgeAt: null, updatedAt: new Date(now).toISOString() });
  delete record.deleteBatchId;
  delete record.deletedByParentId;
}

function cascadedWith(item, parent) {
  return Boolean(parent.deleteBatchId && item.deletedAt &&
    item.productId === parent.id && item.deletedByParentId === parent.id &&
    item.deleteBatchId === parent.deleteBatchId);
}

function markChildren(state, parent, now, batchId) {
  for (const item of state.productItems) {
    if (item.productId === parent.id && !item.deletedAt) {
      mark(item, now, { deletedByParentId: parent.id, deleteBatchId: batchId });
    }
  }
}

export function trashProduct(store, id, now, batchId) {
  const product = store.state.products.find((row) => row.id === id);
  if (!product) return fail('产品不存在。');
  if (product.deletedAt) return { ok: true, product };
  return store.runPersistMutation('trash', () => {
    mark(product, now, { deleteBatchId: batchId });
    markChildren(store.state, product, now, batchId);
    return { ok: true, product };
  });
}

export function trashItem(store, id, now) {
  const item = store.state.productItems.find((row) => row.id === id);
  if (!item) return fail('未找到该件产品。');
  if (item.deletedAt) return { ok: true, item };
  const parent = store.state.products.find((row) => row.id === item.productId);
  if (!parent || parent.deletedAt) return fail('所属产品当前不在妆匣里。');
  return store.runPersistMutation('trash', () => {
    mark(item, now);
    return { ok: true, item };
  });
}

export function listTrash(state, now = Date.now()) {
  const products = new Map(state.products.map((product) => [product.id, product]));
  const rows = [];
  function add(kind, record, parent = null) {
    const expires = deadline(record);
    rows.push({
      key: kind + ':' + record.id, kind, record, parent,
      expired: now >= expires,
      remainingDays: Number.isFinite(expires) ? Math.max(0, Math.ceil((expires - now) / day)) : null,
    });
  }
  for (const product of state.products.filter((row) => row.deletedAt)) add('product', product);
  for (const item of state.productItems.filter((row) => row.deletedAt)) {
    const parent = products.get(item.productId) || null;
    if (!parent?.deletedAt || !cascadedWith(item, parent)) add('item', item, parent);
  }
  for (const look of state.looks.filter((row) => row.deletedAt)) add('look', look);
  return rows.sort((a, b) => String(b.record.deletedAt).localeCompare(String(a.record.deletedAt)));
}

function selection(state, keys, now) {
  const rows = new Map(listTrash(state, now).map((row) => [row.key, row]));
  return [...new Set(keys)].map((key) => rows.get(key));
}

export function restoreTrash(store, keys, { now = Date.now(), includeParents = false } = {}) {
  const rows = selection(store.state, keys, now);
  if (!rows.length || rows.some((row) => !row || row.expired)) return fail('有记录已到期或已不在回收站，请重新选择。');
  const items = rows.filter((row) => row.kind === 'item');
  if (items.some(({ parent }) => !parent)) return fail('所属产品已不存在，这件库存无法恢复。可单独彻底删除这条记录。');
  const fullProducts = new Set(rows.filter((row) => row.kind === 'product').map(({ record }) => record));
  const partialProducts = new Set(items.map(({ parent }) => parent).filter((parent) =>
    parent.deletedAt && !fullProducts.has(parent)));
  if ([...partialProducts].some((parent) => now >= deadline(parent))) {
    return fail('所属产品已到期，这件库存无法恢复。');
  }
  if (partialProducts.size && !includeParents) {
    return { ok: false, needsParents: true, parents: [...partialProducts].map(({ name }) => name) };
  }
  return store.runPersistMutation('trash', () => {
    for (const parent of fullProducts) {
      for (const item of store.state.productItems) {
        if (cascadedWith(item, parent)) clear(item, now);
      }
      clear(parent, now);
    }
    for (const parent of partialProducts) {
      // A previously published web build marked only the product. Keep its
      // implicitly deleted children in the bin when restoring just one item.
      if (!parent.deleteBatchId) {
        for (const item of store.state.productItems) {
          if (item.productId === parent.id && !item.deletedAt) {
            Object.assign(item, { deletedAt: parent.deletedAt, purgeAt: parent.purgeAt });
          }
        }
      }
      for (const item of store.state.productItems) {
        if (item.deletedByParentId === parent.id) {
          delete item.deletedByParentId;
          delete item.deleteBatchId;
        }
      }
      clear(parent, now);
    }
    for (const { kind, record } of rows) {
      if (kind !== 'product') clear(record, now);
    }
    return { ok: true, count: rows.length };
  });
}

function unlinkItems(store, items, products) {
  const state = store.state;
  function unlink(record) {
    const item = items.get(record.productItemId);
    if (!item) return;
    const product = products.get(item.productId);
    const snapshot = store.buildProductSnapshot(item.id);
    record.productNameSnapshot ||= snapshot?.productNameSnapshot || '已移除产品';
    record.brandNameSnapshot ??= snapshot?.brandNameSnapshot || '';
    record.shadeSnapshot ??= snapshot?.shadeSnapshot || '';
    record.categorySnapshot ??= snapshot?.categorySnapshot || '';
    record.specSnapshot ??= product?.specification || '';
    record.productItemId = null;
  }

  for (const record of state.lookProductItems) unlink(record);
  for (const routine of state.routines) {
    for (const step of routine.steps) {
      for (const record of step.products) unlink(record);
    }
  }
  for (const log of state.routineLogs) {
    for (const record of log.items) unlink(record);
  }
  for (const record of state.productUsageLogs) unlink(record);
}

export async function deleteTrash(store, keys, now = Date.now()) {
  const rows = selection(store.state, keys, now);
  if (!rows.length || rows.some((row) => !row)) return fail('选择的记录已不在回收站，请重新选择。');
  const state = store.state;
  const ids = (kind) => new Set(rows.filter((row) => row.kind === kind).map(({ record }) => record.id));
  const productIds = ids('product');
  const itemIds = ids('item');
  const lookIds = ids('look');
  const products = new Map(state.products.map((product) => [product.id, product]));
  const items = new Map(state.productItems.filter((item) =>
    itemIds.has(item.id) || productIds.has(item.productId)).map((item) => [item.id, item]));
  const assets = new Set(state.productPhotos.filter((photo) =>
    productIds.has(photo.productId)).map(({ assetId }) => assetId));
  for (const id of lookIds) {
    for (const assetId of store._collectLookAssetIds(id)) assets.add(assetId);
  }
  const result = store.runPersistMutation('trash', () => {
    unlinkItems(store, items, products);
    state.productItems = state.productItems.filter(({ id }) => !items.has(id));
    state.products = state.products.filter(({ id }) => !productIds.has(id));
    state.productPhotos = state.productPhotos.filter(({ productId }) => !productIds.has(productId));
    state.looks = state.looks.filter(({ id }) => !lookIds.has(id));
    for (const table of ['lookPhotos', 'lookProductItems', 'wearReviews']) {
      state[table] = state[table].filter(({ lookId }) => !lookIds.has(lookId));
    }
    const pending = new Set(state.trashPendingAssets || []);
    state.mediaAssets = state.mediaAssets.filter((asset) => {
      if (!assets.has(asset.id) || store.isAssetReferenced(asset.id)) return true;
      if (asset.kind === 'idb') pending.add(asset.id);
      return false;
    });
    if (pending.size) state.trashPendingAssets = [...pending];
    return { ok: true, count: rows.length, purgedLooks: lookIds.size,
      purgedProducts: productIds.size, purgedItems: itemIds.size };
  });
  if (result.ok) await drainTrashAssets(store);
  return result;
}

export async function drainTrashAssets(store) {
  for (const id of store.state.trashPendingAssets || []) {
    try {
      store.assertCurrentWebState();
      if (!store.isAssetReferenced(id) && !store.state.mediaAssets.some((asset) => asset.id === id)) {
        await store.mediaOps.deleteBlob(id);
      }
      const result = store.runPersistMutation('trash', () => {
        const pending = (store.state.trashPendingAssets || []).filter((assetId) => assetId !== id);
        if (pending.length) store.state.trashPendingAssets = pending;
        else delete store.state.trashPendingAssets;
        return { ok: true };
      });
      if (!result.ok) return;
    } catch {
      // Keep the committed queue for a later startup or foreground retry.
      return;
    }
  }
}

export async function purgeTrash(store, now = Date.now()) {
  const expired = listTrash(store.state, now).filter((row) => row.expired);
  if (expired.length) return deleteTrash(store, expired.map(({ key }) => key), now);
  await drainTrashAssets(store);
  return { ok: true, count: 0 };
}
