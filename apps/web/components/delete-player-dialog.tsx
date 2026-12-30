'use client';

import { Button } from '@/components/ui/button';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { Skeleton } from '@/components/ui/skeleton';
import { accountDeletionLines, type AccountDeletionPlan } from '@rallia/shared-utils';
import { Loader2 } from 'lucide-react';
import { useLocale, useTranslations } from 'next-intl';
import { useEffect, useState } from 'react';

interface DeletePlayerDialogProps {
  open: boolean;
  onClose: () => void;
  onDeleted: () => void;
  player: { id: string; name: string };
  isSuspended: boolean;
}

/** Deleting one player: shows what it does to their events and money, then asks. */
export function DeletePlayerDialog({
  open,
  onClose,
  onDeleted,
  player,
  isSuspended,
}: DeletePlayerDialogProps) {
  const t = useTranslations('admin.users.detail.actions');
  const locale = useLocale();
  const [plan, setPlan] = useState<AccountDeletionPlan | null>(null);
  const [notice, setNotice] = useState<'loadError' | 'changed' | 'failed' | null>(null);
  const [isDeleting, setIsDeleting] = useState(false);

  useEffect(() => {
    if (!open) return;
    let current = true;
    fetch(`/api/admin/players?deletionPlan=${player.id}`)
      .then(async response => {
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const body = (await response.json()) as { plan: AccountDeletionPlan };
        if (current) setPlan(body.plan);
      })
      .catch(error => {
        console.error('Deletion plan error:', error);
        if (current) setNotice('loadError');
      });
    return () => {
      current = false;
      setPlan(null);
      setNotice(null);
    };
  }, [open, player.id]);

  const handleDelete = async () => {
    if (!plan) return;
    setIsDeleting(true);
    setNotice(null);
    try {
      const response = await fetch('/api/admin/players', {
        method: 'DELETE',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ playerIds: [player.id], token: plan.token }),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const body = (await response.json()) as { plan?: AccountDeletionPlan };
      if (body.plan) {
        setPlan(body.plan);
        setNotice('changed');
      } else {
        onDeleted();
      }
    } catch (error) {
      console.error('Player deletion error:', error);
      setNotice('failed');
    }
    setIsDeleting(false);
  };

  const lines = plan ? accountDeletionLines(plan, locale) : [];

  return (
    <Dialog open={open} onOpenChange={next => !next && !isDeleting && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('deleteConfirmTitle')}</DialogTitle>
          <DialogDescription>
            {t('deleteConfirmDescription', { name: player.name })}
          </DialogDescription>
        </DialogHeader>

        {!plan && notice !== 'loadError' && (
          <div className="space-y-2">
            <Skeleton className="h-4 w-full" />
            <Skeleton className="h-4 w-2/3" />
          </div>
        )}
        {(lines.length > 0 || (plan && isSuspended)) && (
          <div className="max-h-72 space-y-2 overflow-y-auto text-sm">
            <p className="font-medium">{t('deletePlan.intro')}</p>
            <ul className="list-disc space-y-1 pl-5 text-muted-foreground">
              {lines.map((line, i) => (
                <li key={i}>{t(`deletePlan.${line.key}`, line.params)}</li>
              ))}
              {isSuspended && <li>{t('deletePlan.suspended')}</li>}
            </ul>
          </div>
        )}
        {notice && (
          <p role="alert" className="text-sm text-destructive">
            {notice === 'failed' ? t('error') : t(`deletePlan.${notice}`)}
          </p>
        )}

        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={isDeleting}>
            {t('cancel')}
          </Button>
          <Button variant="destructive" onClick={handleDelete} disabled={!plan || isDeleting}>
            {isDeleting ? (
              <>
                <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                {t('deleting')}
              </>
            ) : (
              t('confirm')
            )}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
