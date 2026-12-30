import type { Metadata } from 'next';
import type { Locale } from '@rallia/shared-translations';

import { buildPageMetadata } from '@/lib/seo';

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: Locale }>;
}): Promise<Metadata> {
  const { locale } = await params;
  return buildPageMetadata({
    locale,
    path: '/delete-account',
    namespace: 'seo.deleteAccount',
  });
}

export default function DeleteAccountPage() {
  return (
    <div className="flex flex-col w-full gap-8 pb-16 max-w-2xl">
      <h1 className="text-3xl sm:text-4xl font-bold">Delete Your Account</h1>

      <section className="flex flex-col gap-4">
        <h2 className="text-xl font-semibold">How to delete your account</h2>
        <p className="text-muted-foreground">
          You can delete your Rallia account directly from the mobile app:
        </p>
        <ol className="list-decimal list-inside space-y-2 text-muted-foreground">
          <li>Open the Rallia app</li>
          <li>
            Go to <strong>Settings</strong>
          </li>
          <li>
            Scroll down and tap <strong>Delete Account</strong>
          </li>
          <li>Confirm the deletion when prompted</li>
        </ol>
      </section>

      <section className="flex flex-col gap-4">
        <h2 className="text-xl font-semibold">What happens when you delete your account</h2>
        <p className="text-muted-foreground">
          Deleting your account permanently erases what identifies you, including:
        </p>
        <ul className="list-disc list-inside space-y-2 text-muted-foreground">
          <li>Your name, profile and pictures</li>
          <li>Your email address and phone number</li>
          <li>The messages you wrote</li>
          <li>Your community memberships</li>
          <li>Your sport ratings and preferences</li>
        </ul>
        <p className="text-muted-foreground">
          Upcoming games you host are cancelled, your place in other games is freed, and the other
          players are told. Games you already played stay in the history of the other players,
          without your name.
        </p>
        <p className="text-muted-foreground">
          If you played in or organized a tournament or league, its results, standings and payment
          records are kept for the other players and for accounting, with your name, photo and
          contact details removed.
        </p>
        <p className="text-muted-foreground">
          If you&apos;re in a tournament or league that is still running, you leave it under its
          usual refund rules. If you organize one, a co-organizer takes over, or it is cancelled and
          the entries are refunded. Unused Rallia credit is lost. The app shows you the events and
          amounts before you confirm.
        </p>
        <p className="text-muted-foreground">
          If your account is suspended when it is deleted, we keep a fingerprint of your email
          address, never the address itself, so that it can&apos;t be used to sign up again.
        </p>
        <p className="text-muted-foreground font-medium">
          This action is permanent and cannot be undone.
        </p>
      </section>

      <section className="flex flex-col gap-4">
        <h2 className="text-xl font-semibold">Need help?</h2>
        <p className="text-muted-foreground">
          If you are unable to access the app or need assistance deleting your account, contact us
          at{' '}
          <a href="mailto:contact@rallia.ca" className="text-[var(--primary-600)] underline">
            contact@rallia.ca
          </a>
          .
        </p>
      </section>
    </div>
  );
}
