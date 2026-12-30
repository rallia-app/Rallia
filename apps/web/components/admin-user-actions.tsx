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
import { DeletePlayerDialog } from '@/components/delete-player-dialog';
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

  const [showLift, setShowLift] = useState(false);
  const [isExecuting, setIsExecuting] = useState(false);
  const [showSuspend, setShowSuspend] = useState(false);
  const [showDelete, setShowDelete] = useState(false);

  const handleLift = async () => {
    setIsExecuting(true);
    try {
      await moderationService.liftSuspensions([userId]);
      setShowLift(false);
      router.refresh();
    } catch (error) {
      console.error('Action error:', error);
      alert(tSuspension('liftError'));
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
          <Button variant="default" size="sm" onClick={() => setShowLift(true)}>
            <UserCheck className="h-4 w-4 mr-2" />
            {tSuspension('lift')}
          </Button>
        )}
        <Button variant="destructive" size="sm" onClick={() => setShowDelete(true)}>
          <Trash2 className="h-4 w-4 mr-2" />
          {t('delete')}
        </Button>
      </div>

      <Dialog open={showLift} onOpenChange={setShowLift}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{tSuspension('liftTitle')}</DialogTitle>
            <DialogDescription>{tSuspension('liftConfirm', { name: userName })}</DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button variant="outline" onClick={() => setShowLift(false)} disabled={isExecuting}>
              {t('cancel')}
            </Button>
            <Button onClick={handleLift} disabled={isExecuting}>
              {isExecuting ? (
                <>
                  <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                  {tSuspension('lifting')}
                </>
              ) : (
                t('confirm')
              )}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <DeletePlayerDialog
        open={showDelete}
        onClose={() => setShowDelete(false)}
        onDeleted={() => {
          setShowDelete(false);
          router.push('/admin/users');
          router.refresh();
        }}
        player={{ id: userId, name: userName }}
        isSuspended={isSuspended}
      />

      <SuspendPlayersDialog
        open={showSuspend}
        onClose={() => setShowSuspend(false)}
        onSuspended={() => router.refresh()}
        players={[{ id: userId, name: userName }]}
      />
    </>
  );
}
