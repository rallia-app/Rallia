import {
  DEFAULT_NOTIFICATION_PREFERENCES,
  LEAGUE_NOTIFICATION_TYPES,
  NOTIFICATION_TYPE_CATEGORIES,
  SESSION_NOTIFICATION_TYPES,
  TOURNAMENT_NOTIFICATION_TYPES,
  type ExtendedNotificationTypeEnum,
} from '@rallia/shared-types';

describe('league and tournament notices', () => {
  // A kind outside these groups does nothing when tapped, from the bell or a push.
  it('each open one screen when tapped', () => {
    const groups = [
      TOURNAMENT_NOTIFICATION_TYPES,
      LEAGUE_NOTIFICATION_TYPES,
      SESSION_NOTIFICATION_TYPES,
    ];
    const kinds = Object.entries(NOTIFICATION_TYPE_CATEGORIES)
      .filter(([, category]) => category === 'leagues')
      .map(([kind]) => kind as ExtendedNotificationTypeEnum);

    const astray = kinds.filter(kind => groups.filter(g => g.includes(kind)).length !== 1);
    expect(astray).toEqual([]);
  });
});

describe('the check-in reminder', () => {
  // It repeats every 3 days while the check-in is overdue: no push, no e-mail.
  it('stays in the app by default', () => {
    expect(DEFAULT_NOTIFICATION_PREFERENCES.availability_refresh_reminder).toEqual({
      email: false,
      push: false,
      sms: false,
    });
  });
});
