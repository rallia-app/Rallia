/** Text a spreadsheet would run as a formula; a plain signed number is left alone. */
const FORMULA_START = /^[=+\-@\t\r\n]/;
const PLAIN_NUMBER = /^[+-]?\d+([.,]\d+)?$/;

/** One CSV cell: quoted when needed, and typed text can never run as a formula. */
export function toCsvCell(value: unknown): string {
  if (value === null || value === undefined) return '';

  let text = String(value);
  if (FORMULA_START.test(text) && !PLAIN_NUMBER.test(text)) text = `'${text}`;

  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}
