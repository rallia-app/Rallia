'use client';

import { Alert, AlertDescription } from '@/components/ui/alert';
import { Button } from '@/components/ui/button';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { Label } from '@/components/ui/label';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import { Skeleton } from '@/components/ui/skeleton';
import { Textarea } from '@/components/ui/textarea';
import {
  useSuspendPlayers,
  useSuspensionPreview,
  type SuspensionReason,
} from '@rallia/shared-hooks';
import {
  SUSPENSION_DURATIONS,
  SUSPENSION_MESSAGE_MAX,
  SUSPENSION_REASONS,
  suspensionEndsAt,
  type SuspensionDuration,
} from '@rallia/shared-services';
import { Loader2 } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { useState } from 'react';

interface SuspendPlayersDialogProps {
  open: boolean;
  onClose: () => void;
  onSuspended: () => void;
  players: { id: string; name: string }[];
}

export function SuspendPlayersDialog(props: SuspendPlayersDialogProps) {
  return (
    <Dialog open={props.open} onOpenChange={open => !open && props.onClose()}>
      <DialogContent className="max-h-[90dvh] overflow-y-auto sm:max-w-md">
        {props.open && <SuspendForm {...props} />}
      </DialogContent>
    </Dialog>
  );
}

function SuspendForm({ players, onClose, onSuspended }: SuspendPlayersDialogProps) {
  const t = useTranslations('admin.suspension');
  const tReason = useTranslations('admin.moderation.reportType');
  const [reason, setReason] = useState<SuspensionReason | ''>('');
  const [duration, setDuration] = useState<SuspensionDuration>('day7');
  const [message, setMessage] = useState('');
  const [note, setNote] = useState('');
  const [error, setError] = useState<string | null>(null);

  const ids = players.map(p => p.id);
  const preview = useSuspensionPreview(ids, true);
  const suspend = useSuspendPlayers();

  const handleSubmit = async () => {
    if (!reason) return;
    setError(null);
    try {
      const results = await suspend.mutateAsync({
        playerIds: ids,
        reasonCode: reason,
        playerMessage: message,
        internalNote: note,
        endsAt: suspensionEndsAt(duration),
      });
      const failed = results.filter(r => !r.ok);
      if (failed.length < results.length) onSuspended();
      if (failed.length === 0) {
        onClose();
      } else if (players.length === 1) {
        setError(t(`errors.${failed[0].error ?? 'generic'}`));
      } else {
        const names = failed.map(f => players.find(p => p.id === f.player_id)?.name ?? '?');
        setError(t('someSkipped', { names: names.join(', ') }));
      }
    } catch {
      setError(t('errors.generic'));
    }
  };

  const competitions = [...(preview.data?.tournaments ?? []), ...(preview.data?.leagues ?? [])];
  const noGames = preview.data?.games_to_cancel === 0 && preview.data.games_to_leave === 0;

  return (
    <>
      <DialogHeader>
        <DialogTitle>
          {players.length === 1
            ? t('title', { name: players[0].name })
            : t('titleMany', { count: players.length })}
        </DialogTitle>
        <DialogDescription>{t('intro')}</DialogDescription>
      </DialogHeader>

      <div className="space-y-4 py-2">
        <div className="space-y-1.5">
          <Label htmlFor="suspension-reason">{t('reasonLabel')}</Label>
          <Select value={reason} onValueChange={v => setReason(v as SuspensionReason)}>
            <SelectTrigger id="suspension-reason">
              <SelectValue placeholder={t('reasonPlaceholder')} />
            </SelectTrigger>
            <SelectContent>
              {SUSPENSION_REASONS.map(code => (
                <SelectItem key={code} value={code}>
                  {tReason(code)}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>

        <div className="space-y-1.5">
          <Label htmlFor="suspension-duration">{t('durationLabel')}</Label>
          <Select value={duration} onValueChange={v => setDuration(v as SuspensionDuration)}>
            <SelectTrigger id="suspension-duration">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {SUSPENSION_DURATIONS.map(key => (
                <SelectItem key={key} value={key}>
                  {t(`durations.${key}`)}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>

        <div className="space-y-1.5">
          <Label htmlFor="suspension-message">{t('messageLabel')}</Label>
          <Textarea
            id="suspension-message"
            value={message}
            onChange={e => setMessage(e.target.value)}
            maxLength={SUSPENSION_MESSAGE_MAX}
            rows={2}
          />
          <p className="text-muted-foreground m-0 text-xs">{t('messageHelp')}</p>
        </div>

        <div className="space-y-1.5">
          <Label htmlFor="suspension-note">{t('noteLabel')}</Label>
          <Textarea
            id="suspension-note"
            value={note}
            onChange={e => setNote(e.target.value)}
            rows={2}
          />
          <p className="text-muted-foreground m-0 text-xs">{t('noteHelp')}</p>
        </div>

        <Alert>
          <AlertDescription className="space-y-1">
            {preview.isPending ? (
              <Skeleton className="h-10 w-full" />
            ) : preview.isError ? (
              <p className="m-0">{t('previewFailed')}</p>
            ) : (
              <>
                {noGames && <p className="m-0">{t('noGames')}</p>}
                {preview.data.games_to_cancel > 0 && (
                  <p className="m-0">
                    {t('gamesToCancel', { count: preview.data.games_to_cancel })}
                  </p>
                )}
                {preview.data.games_to_leave > 0 && (
                  <p className="m-0">{t('gamesToLeave', { count: preview.data.games_to_leave })}</p>
                )}
                {competitions.length > 0 && (
                  <p className="m-0">{t('competitions', { names: competitions.join(', ') })}</p>
                )}
                {preview.data.admins > 0 && <p className="m-0">{t('adminsSkipped')}</p>}
              </>
            )}
          </AlertDescription>
        </Alert>

        {error && (
          <Alert variant="destructive">
            <AlertDescription>{error}</AlertDescription>
          </Alert>
        )}
      </div>

      <DialogFooter>
        <Button variant="outline" onClick={onClose} disabled={suspend.isPending}>
          {t('cancel')}
        </Button>
        <Button
          variant="destructive"
          onClick={handleSubmit}
          disabled={!reason || suspend.isPending}
        >
          {suspend.isPending && <Loader2 className="mr-2 h-4 w-4 animate-spin" />}
          {suspend.isPending ? t('submitting') : t('confirm')}
        </Button>
      </DialogFooter>
    </>
  );
}
