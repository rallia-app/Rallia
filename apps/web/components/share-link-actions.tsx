'use client';

import { useState, useSyncExternalStore } from 'react';
import { Check, Link2, Mail, MessageCircle, MessageSquareText, Share } from 'lucide-react';

import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { cn } from '@/lib/utils';

export type ShareMethod = 'native' | 'sms' | 'whatsapp' | 'email' | 'copy';

export interface ShareLinkLabels {
  share: string;
  sms: string;
  whatsapp: string;
  email: string;
  copy: string;
  copied: string;
}

const noopSubscribe = () => () => {};
const hasNativeShare = () => typeof navigator.share === 'function';

/** One big button that opens the device share sheet, plus direct text, WhatsApp, email and copy. */
export function ShareLinkActions({
  url,
  text,
  emailSubject,
  labels,
  onShared,
  className,
}: {
  url: string;
  text: string;
  emailSubject: string;
  labels: ShareLinkLabels;
  onShared?: (method: ShareMethod) => void;
  className?: string;
}) {
  const canShare = useSyncExternalStore(noopSubscribe, hasNativeShare, () => false);
  const [copied, setCopied] = useState(false);
  const [showUrl, setShowUrl] = useState(false);
  const body = `${text}\n${url}`;

  async function copy() {
    try {
      await navigator.clipboard.writeText(url);
      setCopied(true);
      onShared?.('copy');
    } catch {
      setShowUrl(true);
    }
  }

  async function nativeShare() {
    try {
      await navigator.share({ text, url });
    } catch {
      return; // dismissed the share sheet
    }
    onShared?.('native');
  }

  const links: { method: ShareMethod; href: string; label: string; icon: typeof Mail }[] = [
    {
      method: 'sms',
      href: `sms:?&body=${encodeURIComponent(body)}`,
      label: labels.sms,
      icon: MessageSquareText,
    },
    {
      method: 'whatsapp',
      href: `https://wa.me/?text=${encodeURIComponent(body)}`,
      label: labels.whatsapp,
      icon: MessageCircle,
    },
    {
      method: 'email',
      href: `mailto:?subject=${encodeURIComponent(emailSubject)}&body=${encodeURIComponent(body)}`,
      label: labels.email,
      icon: Mail,
    },
  ];

  return (
    <div className={cn('space-y-2', className)}>
      {canShare ? (
        <Button
          type="button"
          size="lg"
          variant="secondary"
          className="h-12 w-full rounded-xl text-base font-semibold"
          onClick={() => void nativeShare()}
        >
          <Share className="size-5" />
          {labels.share}
        </Button>
      ) : null}
      <div className="grid grid-cols-4 gap-2">
        {links.map(({ method, href, label, icon: Icon }) => (
          <Button
            key={method}
            asChild
            variant="outline"
            className="h-16 flex-col gap-1 rounded-xl px-1 text-xs"
          >
            <a
              href={href}
              target={method === 'whatsapp' ? '_blank' : undefined}
              rel={method === 'whatsapp' ? 'noopener noreferrer' : undefined}
              onClick={() => onShared?.(method)}
            >
              <Icon className="size-5" />
              {label}
            </a>
          </Button>
        ))}
        <Button
          type="button"
          variant="outline"
          className="h-16 flex-col gap-1 rounded-xl px-1 text-xs"
          onClick={() => void copy()}
        >
          {copied ? <Check className="size-5" /> : <Link2 className="size-5" />}
          {copied ? labels.copied : labels.copy}
        </Button>
      </div>
      {showUrl ? (
        <Input
          readOnly
          value={url}
          autoFocus
          onFocus={e => e.currentTarget.select()}
          className="text-xs text-muted-foreground"
          aria-label={labels.copy}
        />
      ) : null}
    </div>
  );
}
