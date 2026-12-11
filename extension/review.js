// A small SM-2 inspired scheduler. All dates are UTC ISO-8601; intervals are elapsed days.
export function schedule(entry, rating, now = Date.now()) {
  if (!['again','hard','good','easy'].includes(rating)) throw new Error('Invalid review rating.');
  now = Math.max(now, Date.parse(entry.updated_at || '1970-01-01')+1);
  let ease = entry.ease_factor ?? 2.5;
  let repetitions = entry.repetitions || 0;
  let days;
  if (rating === 'again') { repetitions = 0; days = 10 / 1440; ease -= .2; }
  else {
    repetitions++;
    if (rating === 'hard') { days = Math.max(1, Math.round((entry.interval_days || 1) * 1.2)); ease -= .15; }
    if (rating === 'good') days = repetitions === 1 ? 1 : repetitions === 2 ? 6 : Math.max(1, Math.round(entry.interval_days * ease));
    if (rating === 'easy') { days = Math.max(4, Math.round((entry.interval_days || 1) * ease * 1.3)); ease += .15; }
  }
  return {...entry, review_count: (entry.review_count || 0)+1, repetitions, interval_days: days, ease_factor: Math.max(1.3,ease), next_review_at: new Date(now + days*86400000).toISOString(), updated_at: new Date(now).toISOString(), sync_status: 'pending'};
}
