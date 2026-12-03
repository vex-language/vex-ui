import { ReloadStatus, RESTART_NOTE } from "./runSession";

/** How long saves are gathered into one reload, in milliseconds. */
export const SAVE_WAIT_MS = 100;

/** Returns the status bar text and tooltip for [status]. */
export function statusText(status: ReloadStatus): { text: string; tooltip: string } {
  switch (status.state) {
    case "reloading":
      return { text: `$(sync~spin) ${status.kind === "restart" ? "Restarting…" : "Reloading…"}`, tooltip: "Vex UI is applying your changes" };
    case "reloaded":
      return {
        text: `${status.message.startsWith(RESTART_NOTE) || status.message.startsWith("Restarted") ? "$(debug-restart)" : "$(zap)"} ${status.message}`,
        tooltip: status.message,
      };
    case "failed":
      return { text: `$(error) ${status.message}`, tooltip: `${status.message}. The app runs on unchanged; click to see the problems.` };
  }
}

/** Gathers calls made within [waitMs] of each other into one call of [fn]. */
export function debounce(fn: () => void, waitMs: number): () => void {
  let timer: NodeJS.Timeout | undefined;
  return () => {
    if (timer) clearTimeout(timer);
    timer = setTimeout(() => {
      timer = undefined;
      fn();
    }, waitMs);
  };
}

