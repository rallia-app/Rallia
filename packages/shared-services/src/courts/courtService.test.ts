jest.mock('../supabase', () => ({ supabase: {} }));

import { getCourtLabelNumber } from './courtService';

describe('getCourtLabelNumber', () => {
  it('reads the number from a generic "Court N" name, not court_number', () => {
    expect(getCourtLabelNumber('Court 1', 5)).toBe(1);
    expect(getCourtLabelNumber('court12', null)).toBe(12);
  });

  it('keeps a real court name as-is', () => {
    expect(getCourtLabelNumber('Central', 3)).toBeNull();
    expect(getCourtLabelNumber('Court 2 - Clay', 2)).toBeNull();
  });

  it('falls back to court_number when there is no name', () => {
    expect(getCourtLabelNumber(null, 7)).toBe(7);
    expect(getCourtLabelNumber('  ', 4)).toBe(4);
    expect(getCourtLabelNumber(undefined, null)).toBeNull();
  });
});
