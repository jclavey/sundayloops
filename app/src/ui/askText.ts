// Asking for a line of text in a dialog: on the iPad, typing happens there rather than
// in place, so the keyboard covers nothing that moves (editor/NamePrompt.svelte shows it).

export type TextRequest = {
  title: string;
  detail?: string;
  value: string;
  /** A number: the keyboard for numbers, and no need to be non-empty to be valid. */
  numeric?: boolean;
  /** The button's label (default Save). */
  action?: string;
};

let ask: (r: TextRequest) => Promise<string | null> = async () => null;
/** How to ask (set by NamePrompt). */
export function setTextAsker(f: (r: TextRequest) => Promise<string | null>) { ask = f; }
/** What was typed, or null if cancelled. */
export const askText = (r: TextRequest) => ask(r);
