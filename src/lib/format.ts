const number = new Intl.NumberFormat('en-NG');

export const formatCount = (n: number) => number.format(n);

/** "1 person is asking", "12,431 people are asking". */
export function peopleAsking(n: number): string {
  return n === 1 ? '1 person is asking' : `${formatCount(n)} people are asking`;
}

const lagosDay = new Intl.DateTimeFormat('en-NG', {
  timeZone: 'Africa/Lagos',
  weekday: 'long',
  day: 'numeric',
  month: 'long',
});

const lagosTime = new Intl.DateTimeFormat('en-NG', {
  timeZone: 'Africa/Lagos',
  hour: 'numeric',
  minute: '2-digit',
  hour12: true,
});

const shortDate = new Intl.DateTimeFormat('en-NG', {
  timeZone: 'Africa/Lagos',
  day: 'numeric',
  month: 'long',
  year: 'numeric',
});

/** "Wednesday 16 December". */
export const lagosDayName = (iso: string) => lagosDay.format(new Date(iso)).replace(',', '');

/** "12:00 noon", "3:30 pm". */
export function lagosClock(iso: string): string {
  const text = lagosTime.format(new Date(iso)).toLowerCase();
  return text === '12:00 pm' ? '12:00 noon' : text;
}

/** "16 December 2026". */
export const lagosDate = (iso: string) => shortDate.format(new Date(iso));

/** "14 days, 3 hours", "5 hours, 20 minutes", "less than a minute", or null if past. */
export function timeLeft(iso: string, now = Date.now()): string | null {
  const ms = new Date(iso).getTime() - now;
  if (ms <= 0) return null;
  const minutes = Math.floor(ms / 60000);
  const days = Math.floor(minutes / 1440);
  const hours = Math.floor((minutes % 1440) / 60);
  const mins = minutes % 60;
  const unit = (n: number, word: string) => `${n} ${word}${n === 1 ? '' : 's'}`;
  if (days > 0) return hours > 0 ? `${unit(days, 'day')}, ${unit(hours, 'hour')}` : unit(days, 'day');
  if (hours > 0) return mins > 0 ? `${unit(hours, 'hour')}, ${unit(mins, 'minute')}` : unit(hours, 'hour');
  return mins > 0 ? unit(mins, 'minute') : 'less than a minute';
}

export const raceName = (race: { type: string; state_code: string | null }) =>
  race.type === 'presidential' ? 'Presidential race' : `Governorship race (${race.state_code})`;
