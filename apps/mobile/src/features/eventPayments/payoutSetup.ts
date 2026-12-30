import { Alert } from 'react-native';
import * as WebBrowser from 'expo-web-browser';
import { getMyPayoutAccount, supabase } from '@rallia/shared-services';

import type { TranslationKey } from '../../hooks';

const RETURN_URL = 'rallia://stripe-connect-return';
const MAX_LINKS = 3;

export type BusinessType = 'individual' | 'company';

/**
 * Opens a Stripe setup page. Its link works once and for a few minutes: when
 * Stripe sends the organizer back for a new one, open that one right away.
 * Returns whether they came back from the end of the setup.
 */
async function openSetupPage(getUrl: () => Promise<string | null>): Promise<boolean> {
  for (let i = 0; i < MAX_LINKS; i++) {
    const url = await getUrl();
    if (!url) return false;
    // The app's own scheme: the page closes by itself only on that one.
    const result = await WebBrowser.openAuthSessionAsync(url, RETURN_URL);
    if (result.type !== 'success') return false;
    if (!result.url.includes('refresh=1')) return true;
  }
  throw new Error('SETUP_LINK_EXPIRED');
}

/** The account keeps the type it was submitted with: say so, then carry on or stop. */
const confirmKeptType = (kept: BusinessType, t: (key: TranslationKey) => string) =>
  new Promise<boolean>(resolve =>
    Alert.alert(
      t('payoutSetup.keptTypeTitle'),
      t(kept === 'individual' ? 'payoutSetup.keptIndividual' : 'payoutSetup.keptCompany'),
      [
        { text: t('common.cancel'), style: 'cancel', onPress: () => resolve(false) },
        { text: t('common.continue'), onPress: () => resolve(true) },
      ],
      { onDismiss: () => resolve(false) }
    )
  );

/** Starts, or picks up, the setup of the account that receives entry fees. */
export async function startPayoutSetup(
  businessType: BusinessType,
  t: (key: TranslationKey) => string
): Promise<boolean> {
  let warned = false;
  return openSetupPage(async () => {
    const { data, error } = await supabase.functions.invoke('player-stripe-onboard', {
      body: { businessType },
    });
    if (error || !data?.url) throw new Error(error?.message);
    if (data.keptBusinessType && !warned) {
      warned = true;
      if (!(await confirmKeptType(data.keptBusinessType, t))) return null;
    }
    return data.url;
  });
}

/** Opens the organizer's Stripe dashboard, or the setup they have not finished. */
export async function openPayoutAccount(): Promise<void> {
  await openSetupPage(async () => {
    const { data, error } = await supabase.functions.invoke('player-stripe-manage');
    if (error || !data?.url) throw new Error(error?.message);
    return data.url;
  });
}

const askBusinessType = (t: (key: TranslationKey) => string) =>
  new Promise<BusinessType | null>(resolve =>
    Alert.alert(
      t('tournamentDetail.payments.payoutsSetupTitle'),
      undefined,
      [
        { text: t('common.cancel'), style: 'cancel', onPress: () => resolve(null) },
        {
          text: t('tournamentDetail.payments.onboardTypeIndividual'),
          onPress: () => resolve('individual'),
        },
        {
          text: t('tournamentDetail.payments.onboardTypeBusiness'),
          onPress: () => resolve('company'),
        },
      ],
      { onDismiss: () => resolve(null) }
    )
  );

/** The setup not finished yet, or a new one when Stripe has no account for them. */
export async function openOrStartPayoutSetup(t: (key: TranslationKey) => string): Promise<void> {
  if (await getMyPayoutAccount()) return openPayoutAccount();
  const businessType = await askBusinessType(t);
  if (businessType) await startPayoutSetup(businessType, t);
}
