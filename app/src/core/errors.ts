// Errors the core raises that the app words in its own way (editor/errors.ts).
// Their messages are for the AI assistant and Copy Details, so they may say
// what to do; the app's banners only say what happened.

/** A project file that's newer than this app: a newer file version, or a layer type it doesn't have. */
export class NewerFileError extends Error {}

/** An image that's mostly transparent, so it has no colours to take a palette from. */
export class TransparentImageError extends Error {}
