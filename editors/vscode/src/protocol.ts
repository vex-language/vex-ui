/** The version of the CLI's JSON lines that this extension reads. */
export const PROTOCOL_VERSION = 1;

/** A platform the CLI can run apps on. */
export type Platform = "ios" | "android" | "headless" | "macos";

/** A device, simulator or emulator as `devices --json` reports it. */
export interface Device {
  id: string;
  name: string;
  platform: Platform;
  kind: "simulator" | "emulator" | "physical";
  state: "booted" | "shutdown" | "connected" | "unavailable";
  osVersion?: string;
  runtime?: string;
  reason?: string;
}

/** A change to the device list from `devices --watch --json`. */
export interface DeviceEvent {
  event: "added" | "removed" | "changed";
  device: Device;
}

/** A line of `run --json` output. */
export type RunEvent =
  | { event: "building" | "installing" | "launching"; message?: string }
  | { event: "launched"; pid?: number; appId?: string }
  | { event: "log"; stream: "stdout" | "stderr" | "oslog"; text: string; timestamp?: string }
  | { event: "exited"; code?: number; signal?: string }
  | { event: "error"; message: string; file?: string; line?: number; column?: number };

/** Returns why a first JSON line can't be read by this extension, or undefined when it can. */
export function protocolError(first: Record<string, unknown>): string | undefined {
  const version = first.protocol;
  if (version === PROTOCOL_VERSION) return undefined;
  if (version === undefined) {
    return "the Vex UI tools didn't report a protocol version. Update the ui package or this extension.";
  }
  const which = typeof version === "number" && version > PROTOCOL_VERSION ? "this extension" : "the ui package";
  return `the Vex UI tools speak protocol ${String(version)}, but this extension reads protocol ${PROTOCOL_VERSION}. Update ${which}.`;
}

/** Reports whether [line] is only the protocol header, with nothing else to read. */
export function isHeaderOnly(line: Record<string, unknown>): boolean {
  return Object.keys(line).every((k) => k === "protocol" || k === "tool" || k === "version");
}

const platforms: readonly Platform[] = ["ios", "android", "macos", "headless"];

/** Returns [value] as a [Device] when it has the fields every device has. */
export function asDevice(value: unknown): Device | undefined {
  if (typeof value !== "object" || value === null) return undefined;
  const d = value as Record<string, unknown>;
  if (typeof d.id !== "string" || typeof d.name !== "string") return undefined;
  if (!platforms.includes(d.platform as Platform)) return undefined;
  return d as unknown as Device;
}

/** Returns the platform's display name: `iOS`, `Android`, `macOS` or `Headless`. */
export function platformName(platform: Platform): string {
  switch (platform) {
    case "ios":
      return "iOS";
    case "android":
      return "Android";
    case "macos":
      return "macOS";
    case "headless":
      return "Headless";
  }
}

/** Returns the label of [device] for the status bar, such as `iPhone 17 (iOS 26.4)`. */
export function deviceLabel(device: Device): string {
  if (device.platform === "headless") return device.name;
  const os = device.osVersion ? `${platformName(device.platform)} ${device.osVersion}` : platformName(device.platform);
  return `${device.name} (${os})`;
}

/** Reports whether apps can be run on [device] without starting it first. */
export function isReady(device: Device): boolean {
  return device.state === "booted" || device.state === "connected";
}

/** What choosing an entry of the device picker does. */
export type PickAction = "select" | "boot" | "launch" | "unavailable";

/** A section of the device picker: one platform's devices, ready ones first. */
export interface DeviceGroup {
  platform: Platform;
  entries: { device: Device; action: PickAction }[];
}

/** Returns what choosing [device] in the picker does. */
export function pickAction(device: Device): PickAction {
  if (device.state === "unavailable") return "unavailable";
  if (isReady(device)) return "select";
  return device.kind === "emulator" ? "launch" : "boot";
}

const actionOrder: Record<PickAction, number> = { select: 0, boot: 1, launch: 1, unavailable: 2 };

/** Returns [devices] grouped by platform: ready devices first, then ones to start, then unavailable ones. */
export function groupDevices(devices: readonly Device[]): DeviceGroup[] {
  const groups: DeviceGroup[] = [];
  for (const platform of platforms) {
    const entries = devices
      .filter((d) => d.platform === platform)
      .map((device) => ({ device, action: pickAction(device) }))
      .sort((a, b) => actionOrder[a.action] - actionOrder[b.action] || a.device.name.localeCompare(b.device.name));
    if (entries.length > 0) groups.push({ platform, entries });
  }
  return groups;
}

/** Returns the device to use when none was chosen: the first ready one, preferring simulators and phones. */
export function defaultDevice(devices: readonly Device[]): Device | undefined {
  const ready = devices.filter(isReady);
  return ready.find((d) => d.platform !== "headless") ?? ready[0];
}
