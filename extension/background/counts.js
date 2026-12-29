// How much was done today, for the popup. Numbers only.
export const dayOf = (date) =>
  [date.getFullYear(), date.getMonth() + 1, date.getDate()].map((part) => String(part).padStart(2, "0")).join("-");

/** Adds to the counts of today; those of another day are dropped. */
export function count(counts, name, amount, now = new Date()) {
  const day = dayOf(now);
  const today = counts?.day === day ? counts : { day, protected: 0, restored: 0, blocked: 0, original: 0 };
  return { ...today, [name]: (today[name] ?? 0) + amount };
}

export const total = (labels) => Object.values(labels ?? {}).reduce((sum, amount) => sum + amount, 0);
