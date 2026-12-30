import { toCsvCell } from './csv';

describe('toCsvCell', () => {
  it.each(['=1+1', '+1+1', '-1+1', '@SUM(A1)', '\t=1', '\r=1', '\n=1'])(
    'makes %j plain text',
    typed => {
      expect(toCsvCell(typed).replace(/^"/, '').startsWith("'")).toBe(true);
    }
  );

  it('still quotes a neutralised value that holds a comma or a quote', () => {
    expect(toCsvCell('=A("x",1)')).toBe('"\'=A(""x"",1)"');
  });

  it('leaves ordinary names, dates and numbers as they are', () => {
    expect(toCsvCell('Jean-Marc')).toBe('Jean-Marc');
    expect(toCsvCell("O'Neil")).toBe("O'Neil");
    expect(toCsvCell('2026-12-27')).toBe('2026-12-27');
    expect(toCsvCell(-4.5)).toBe('-4.5');
    expect(toCsvCell('+3')).toBe('+3');
  });

  it('quotes commas, quotes and every kind of line break', () => {
    expect(toCsvCell('a,b')).toBe('"a,b"');
    expect(toCsvCell('a"b')).toBe('"a""b"');
    expect(toCsvCell('a\rb')).toBe('"a\rb"');
    expect(toCsvCell('a\nb')).toBe('"a\nb"');
  });

  it('writes nothing for a missing value', () => {
    expect(toCsvCell(null)).toBe('');
    expect(toCsvCell(undefined)).toBe('');
  });
});
