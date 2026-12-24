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
import { SuspendPlayersDialog } from '@/components/suspend-players-dialog';
import { useRouter } from '@/i18n/navigation';
import { moderationService } from '@rallia/shared-services';
import { Ban, Loader2, Trash2, UserCheck } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { useState } from 'react';

interface AdminUserActionsProps {
  userId: string;
  userName: string;
  /** Access is really cut. */
  isSuspended: boolean;
  /** Suspended, or marked so before suspensions cut access. */
  canLift: boolean;
}

export function AdminUserActions({
  userId,
  userName,
  isSuspended,
  canLift,
}: AdminUserActionsProps) {
  const t = useTranslations('admin.users.detail.actions');
  const tSuspension = useTranslations('admin.suspension');
  const router = useRouter();

  const [confirmAction, setConfirmAction] = useState<'lift' | 'delete' | null>(null);
  const [isExecuting, setIsExecuting] = useState(false);
  const [showSuspend, setShowSuspend] = useState(false);

  const handleExecute = async () => {
    if (!confirmAction) return;
    setIsExecuting(true);
    try {
      if (confirmAction === 'delete') {
        const response = await fetch('/api/admin/players', {
          method: 'DELETE',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ playerIds: [userId] }),
        });
        if (!response.ok) {
          const errorData = await response.json();
          throw new Error(errorData.error || 'Failed to delete player');
        }
        setConfirmAction(null);
        router.push('/admin/users');
        router.refresh();
        return;
      }

      await moderationService.liftSuspensions([userId]);
      setConfirmAction(null);
      router.refresh();
    } catch (error) {
      console.error('Action error:', error);
      alert(confirmAction === 'lift' ? tSuspension('liftError') : t('error'));
    } finally {
      setIsExecuting(false);
    }
  };

  return (
    <>
      <div className="flex items-center gap-2">
        {!isSuspended && (
          <Button variant="destructive" size="sm" onClick={() => setShowSuspend(true)}>
            <Ban className="h-4 w-4 mr-2" />
            {tSuspension('suspend')}
          </Button>
        )}
        {canLift && (
          <Button variant="default" size="sm" onClick={() => setConfirmAction('lift')}>
            <UserCheck className="h-4 w-4 mr-2" />
            {tSuspension('lift')}
          </Button>
        )}
        <Button variant="destructive" size="sm" onClick={() => setConfirmAction('delete')}>
          <Trash2 className="h-4 w-4 mr-2" />
          {t('delete')}
        </Button>
      </div>

      {/* Lift / delete confirmation */}
      <Dialog open={!!confirmAction} onOpenChange={open => !open && setConfirmAction(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>
              {confirmAction === 'delete' ? t('deleteConfirmTitle') : tSuspension('liftTitle')}
            </DialogTitle>
            <DialogDescription>
              {confirmAction === 'delete'
                ? t('deleteConfirmDescription', { name: userName })
                : tSuspension('liftConfirm', { name: userName })}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button variant="outline" onClick={() => setConfirmAction(null)} disabled={isExecuting}>
              {t('cancel')}
            </Button>
            <Button
              variant={confirmAction === 'lift' ? 'default' : 'destructive'}
              onClick={handleExecute}
              disabled={isExecuting}
            >
              {isExecuting ? (
                <>
                  <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                  {confirmAction === 'delete' ? t('deleting') : tSuspension('lifting')}
                </>
              ) : (
                t('confirm')
              )}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <SuspendPlayersDialog
        open={showSuspend}
        onClose={() => setShowSuspend(false)}
        onSuspended={() => router.refresh()}
        players={[{ id: userId, name: userName }]}
      />
    </>
  );
}
