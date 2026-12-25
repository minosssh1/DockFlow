import type { MiddleClickActionId, SmartCloseScenarioId } from '../data/dockflowData';

export interface DockHoverTooltip {
  index: number;
  name: string;
  hint: string;
  screenX: number;
  screenY: number;
}

export type ResolvedTheme = 'light' | 'dark';
export type UIChannel = 'hoveredDock' | 'genie' | 'smartClose' | 'monolithDragging';

export interface StageState {
  scrollSection: number;
  genieScrollProgress: number;
  genieManualTarget: number | null;
  smartCloseScenario: SmartCloseScenarioId;
  smartCloseClosed: boolean;
  middleClickAction: MiddleClickActionId;
  hapticPulseCount: number;
  bounceIconIndex: number;
  bounceSeq: number;
  /** Active focused icon index from direct 3D Dock click in Hero (-1 = default) */
  focusedIconIndex: number;
  theme: ResolvedTheme;
  pointerX: number;
  pointerY: number;
  monolithDragX: number;
  monolithDragY: number;
  monolithDragging: boolean;
  hoveredDock: DockHoverTooltip | null;
}

type StageListener = () => void;
type GenieScrollListener = (progress: number) => void;

class StageBridge {
  public state: StageState = {
    scrollSection: 0,
    genieScrollProgress: 0,
    genieManualTarget: null,
    smartCloseScenario: 'standard',
    smartCloseClosed: false,
    middleClickAction: 'newWindow',
    hapticPulseCount: 0,
    bounceIconIndex: -1,
    bounceSeq: 0,
    focusedIconIndex: -1,
    theme: 'light',
    pointerX: 0,
    pointerY: 0,
    monolithDragX: 0,
    monolithDragY: 0,
    monolithDragging: false,
    hoveredDock: null,
  };

  private listeners = new Set<StageListener>();
  private genieScrollListeners = new Set<GenieScrollListener>();
  private uiChannels: Record<UIChannel, Set<StageListener>> = {
    hoveredDock: new Set(),
    genie: new Set(),
    smartClose: new Set(),
    monolithDragging: new Set(),
  };

  public subscribe(fn: StageListener): () => void {
    this.listeners.add(fn);
    return () => {
      this.listeners.delete(fn);
    };
  }

  public subscribeGenieScroll(fn: GenieScrollListener): () => void {
    this.genieScrollListeners.add(fn);
    return () => {
      this.genieScrollListeners.delete(fn);
    };
  }

  public subscribeUIKey(channel: UIChannel, fn: StageListener): () => void {
    const set = this.uiChannels[channel];
    set.add(fn);
    return () => {
      set.delete(fn);
    };
  }

  public notify(): void {
    for (const fn of this.listeners) fn();
  }

  public notifyUIKey(channel: UIChannel): void {
    for (const fn of this.uiChannels[channel]) fn();
  }

  /** Zero-allocation scroll update path (fires only when values meaningfully change). */
  public setScroll(scrollSection: number, genieScrollProgress: number): void {
    const secChanged = Math.abs(this.state.scrollSection - scrollSection) > 1e-4;
    const genieChanged = Math.abs(this.state.genieScrollProgress - genieScrollProgress) > 1e-3;
    if (!secChanged && !genieChanged) return;
    this.state.scrollSection = scrollSection;
    this.state.genieScrollProgress = genieScrollProgress;
    this.notify();
    if (genieChanged && this.state.genieManualTarget === null) {
      for (const fn of this.genieScrollListeners) fn(genieScrollProgress);
    }
  }

  public update(partial: Partial<StageState>, uiChannel?: UIChannel | true): void {
    Object.assign(this.state, partial);
    this.notify();
    if (uiChannel === true) {
      if ('hoveredDock' in partial) this.notifyUIKey('hoveredDock');
      if ('genieManualTarget' in partial) this.notifyUIKey('genie');
      if ('smartCloseScenario' in partial || 'smartCloseClosed' in partial) {
        this.notifyUIKey('smartClose');
      }
      if ('monolithDragging' in partial) this.notifyUIKey('monolithDragging');
    } else if (uiChannel) {
      this.notifyUIKey(uiChannel);
    }
  }

  public triggerHapticPulse(): void {
    this.state.hapticPulseCount += 1;
    this.notify();
  }

  public triggerIconBounce(index: number): void {
    this.state.bounceIconIndex = index;
    this.state.bounceSeq += 1;
    this.notify();
  }
}

export const stageBridge = new StageBridge();
