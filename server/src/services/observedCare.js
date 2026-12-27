// Compare the exact previous instant displayed on the phone with the stored
// value in one Mongo write. If the response was lost, resending the same
// observation cannot advance the timestamp a second time. No new collection,
// no secrets, and no client-supplied write time.
export function parseObservedAt(value) {
  if (value === null) return null; // never marked
  if (typeof value !== 'string' || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(?:000)?Z$/.test(value)) {
    throw new TypeError('Некорректное время предыдущей отметки.');
  }
  const date = new Date(value);
  const expected = value.slice(0, 23) + 'Z';
  if (!Number.isFinite(+date) || date.toISOString() !== expected) {
    throw new TypeError('Некорректное время предыдущей отметки.');
  }
  return date;
}
export const marks = {
  water: ['lastWateredAt', 'wateringSnoozedUntil', 'lastWaterNotifiedAt', 'lastWaterDeliveredAt'],
  fertilize: ['lastFertilizedAt', 'fertilizingSnoozedUntil', 'lastFertilizeNotifiedAt', 'lastFertilizeDeliveredAt'],
};

export async function recordObservedCare({store, plantId, userId, action, observed, now = new Date()}) {
  const [field, snooze, notified, delivered] = marks[action];
  const previous = parseObservedAt(observed);
  // Never let a repeated request compare equal after a write (or move
  // backwards if this host's clock rolled back).
  const instant = new Date(Math.max(+now, previous === null ? -Infinity : +previous + 1));
  return store.findOneAndUpdate(
    { _id: plantId, userId, [field]: previous },
    { $set: { [field]: instant, [snooze]: null, [notified]: null, [delivered]: null } },
    { new: true, runValidators: true },
  );
}

// Mounted behind the original requireAuth middleware in the app; dependencies
// are explicit so the exact HTTP branch can be checked against a private DB.
export async function handleObservedCare(req, res, {store, action, validId, sync, view}) {
  if (!validId(req.params.id)) return res.status(400).json({ error: 'Некорректный идентификатор растения' });
  try { parseObservedAt(req.body.observedAt); }
  catch (e) { return res.status(400).json({ error: e.message }); }
  const plant = await recordObservedCare({store, plantId: req.params.id, userId: req.user._id, action, observed: req.body.observedAt});
  if (!plant) {
    if (!await store.exists({_id: req.params.id, userId: req.user._id})) return res.status(404).json({ error: 'Растение не найдено' });
    return res.status(409).json({code: 'CARE_CHANGED', error: 'Эта отметка ухода уже изменилась. Проверьте обновлённую карточку.'});
  }
  await sync(plant);
  return res.json({plant: await view(plant)});
}
