import type { MessageWithSender, ReactionSummary } from './chatTypes';
import {
  RALLIA_PLAYER_ID,
  hideBlockedMessages,
  hideBlockedReactions,
  isHiddenSender,
} from './hiddenMessages';

const BLOCKED = new Set(['b']);

const msg = (over: Partial<MessageWithSender>): MessageWithSender =>
  ({
    id: 'm1',
    conversation_id: 'conv',
    sender_id: 'c',
    content: 'secret',
    status: 'sent',
    message_type: 'user',
    metadata: null,
    sender: null,
    reply_to: null,
    ...over,
  }) as MessageWithSender;

describe('hideBlockedMessages', () => {
  it('returns the same list when nobody is blocked', () => {
    const list = [msg({ sender_id: 'b' })];
    expect(hideBlockedMessages(list, new Set())).toBe(list);
  });

  it('removes the text of a blocked person and leaves the others alone', () => {
    const other = msg({ id: 'm2', sender_id: 'c' });
    const [hidden, kept] = hideBlockedMessages(
      [msg({ sender_id: 'b', metadata: { text: 'secret' } as never }), other],
      BLOCKED
    );
    expect(hidden).toMatchObject({ id: 'm1', is_hidden: true, content: '', metadata: null });
    expect(JSON.stringify(hidden)).not.toContain('secret');
    expect(kept).toBe(other);
  });

  it.each(['match_share', 'match_organizer'] as const)('hides a %s card in a shared chat', type => {
    const [card] = hideBlockedMessages([msg({ sender_id: 'b', message_type: type })], BLOCKED);
    expect(card).toMatchObject({ is_hidden: true, message_type: 'user' });
  });

  it("keeps cards of times usable in a drawn game's chat, but hides the texts", () => {
    const card = msg({ sender_id: 'b', message_type: 'match_organizer' });
    const [kept, text] = hideBlockedMessages([card, msg({ sender_id: 'b' })], BLOCKED, true);
    expect(kept).toBe(card);
    expect(text.is_hidden).toBe(true);
  });

  it('hides the quote when someone else replies to a blocked person', () => {
    const [reply] = hideBlockedMessages(
      [
        msg({
          content: 'I agree',
          reply_to: { id: 'q', sender_id: 'b', sender_name: 'Bob', content: 'secret' },
        }),
      ],
      BLOCKED
    );
    expect(reply.content).toBe('I agree');
    expect(reply.reply_to).toMatchObject({ is_hidden: true, content: '', sender_name: '' });
  });

  it('never hides the Rallia account', () => {
    const system = msg({ sender_id: RALLIA_PLAYER_ID });
    const blocked = new Set([RALLIA_PLAYER_ID]);
    expect(hideBlockedMessages([system], blocked)[0]).toBe(system);
    expect(isHiddenSender(RALLIA_PLAYER_ID, blocked)).toBe(false);
  });
});

describe('hideBlockedReactions', () => {
  it('drops the blocked share of a count, and reactions left by nobody else', () => {
    const player = (id: string) => ({ id, first_name: id });
    const reactions = new Map<string, ReactionSummary[]>([
      [
        'm1',
        [
          { emoji: '👍', count: 2, players: [player('b'), player('c')], hasReacted: false },
          { emoji: '😂', count: 1, players: [player('b')], hasReacted: false },
        ],
      ],
    ]);
    expect(hideBlockedReactions(reactions, BLOCKED).get('m1')).toEqual([
      { emoji: '👍', count: 1, players: [player('c')], hasReacted: false },
    ]);
  });
});
