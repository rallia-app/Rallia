'use client';

import { Loader2 } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { useState } from 'react';
import type { CoachStatus } from '@rallia/shared-types';

import { Button } from '@/components/ui/button';
import { Textarea } from '@/components/ui/textarea';
import { useRouter } from '@/i18n/navigation';

type Decision = Exclude<CoachStatus, 'pending'>;

const ACTIONS: Record<CoachStatus, Decision[]> = {
  pending: ['approved', 'rejected'],
  approved: ['suspended'],
  rejected: ['approved'],
  suspended: ['approved'],
};

export function CoachReviewActions({ coachId, status }: { coachId: string; status: CoachStatus }) {
  const t = useTranslations('admin.coaches');
  const router = useRouter();
  const [pending, setPending] = useState<Decision | null>(null);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const needsNote = pending === 'rejected' || pending === 'suspended';

  const submit = async (decision: Decision) => {
    setBusy(true);
    setError(null);
    const res = await fetch(`/api/admin/coaches/${coachId}/review`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ status: decision, note: note.trim() || null }),
    }).catch(() => null);
    setBusy(false);
    if (!res?.ok) {
      const body = res ? await res.json().catch(() => ({})) : {};
      setError(body.error === 'NOTE_REQUIRED' ? t('errors.noteRequired') : t('errors.generic'));
      return;
    }
    setPending(null);
    setNote('');
    router.refresh();
  };

  const actionLabel = (d: Decision) =>
    d === 'approved' && status !== 'pending' ? t('actions.reinstate') : t(`actions.${d}`);

  if (pending && needsNote) {
    return (
      <div className="flex flex-col gap-2">
        <Textarea
          rows={3}
          placeholder={t('notePlaceholder')}
          value={note}
          onChange={e => setNote(e.target.value)}
        />
        {error && <p className="m-0 text-sm text-destructive">{error}</p>}
        <div className="flex gap-2">
          <Button
            size="sm"
            variant="destructive"
            disabled={busy || note.trim().length === 0}
            onClick={() => submit(pending)}
          >
            {busy && <Loader2 className="size-4 animate-spin" />}
            {actionLabel(pending)}
          </Button>
          <Button size="sm" variant="ghost" disabled={busy} onClick={() => setPending(null)}>
            {t('actions.cancel')}
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-wrap gap-2">
        {ACTIONS[status].map(d => (
          <Button
            key={d}
            size="sm"
            variant={d === 'approved' ? 'default' : 'outline'}
            disabled={busy}
            onClick={() => (d === 'approved' ? submit(d) : setPending(d))}
          >
            {busy && d === 'approved' && <Loader2 className="size-4 animate-spin" />}
            {actionLabel(d)}
          </Button>
        ))}
      </div>
      {error && <p className="m-0 text-sm text-destructive">{error}</p>}
    </div>
  );
}
