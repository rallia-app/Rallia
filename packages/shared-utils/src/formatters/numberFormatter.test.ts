import { formatRadiusKm, radiusKmToMiles, radiusMilesToKm } from './numberFormatter';

describe('formatRadiusKm', () => {
  it('keeps km as stored', () => {
    expect(formatRadiusKm(10)).toBe('10 km');
  });

  it('shows whole miles', () => {
    expect(formatRadiusKm(10, 'mi')).toBe('6 mi');
    expect(formatRadiusKm(5, 'mi')).toBe('3 mi');
    expect(formatRadiusKm(50, 'mi')).toBe('31 mi');
  });

  it('keeps a decimal under one mile', () => {
    expect(formatRadiusKm(1, 'mi')).toBe('0.6 mi');
  });
});

describe('radius conversions', () => {
  it('round-trips every whole mile from 1 to 31', () => {
    for (let mi = 1; mi <= 31; mi++) {
      expect(radiusKmToMiles(radiusMilesToKm(mi))).toBe(mi);
      expect(formatRadiusKm(radiusMilesToKm(mi), 'mi')).toBe(`${mi} mi`);
    }
  });
});
