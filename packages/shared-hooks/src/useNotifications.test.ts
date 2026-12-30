import { getOtherSportNames } from './useNotifications';

const tennis = { name: 'tennis' };
const pickleball = { name: 'pickleball' };

describe('getOtherSportNames', () => {
  it('names the sports waiting behind the switch', () => {
    expect(getOtherSportNames([tennis, pickleball], 'tennis')).toEqual(['pickleball']);
  });

  it('leaves out a sport the player turned off, so its notices show', () => {
    expect(getOtherSportNames([tennis], 'tennis')).toEqual([]);
  });

  it('hides nothing when no sport is selected', () => {
    expect(getOtherSportNames([tennis, pickleball], undefined)).toEqual([]);
    expect(getOtherSportNames([], undefined)).toEqual([]);
  });
});
