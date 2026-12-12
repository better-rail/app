/** The date the Android picker opens on: a planned time still ahead, else now (Android `DateTimeDialog`'s `initial`). */
export function openingDate(planned: Date, now: Date): Date {
  return planned.getTime() > now.getTime() ? planned : now
}

/**
 * The date Back keeps (Android `dismissedDate`): the wheel's, once the rider moved it off the one it opened on.
 * Undefined leaves the planned time as it was, as when only leave/arrive changed.
 */
export function dismissedDate(opened: Date, picked: Date, touched: boolean): Date | undefined {
  return touched && picked.getTime() !== opened.getTime() ? picked : undefined
}
