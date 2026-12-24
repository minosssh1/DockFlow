import type { MiddleClickActionId, SmartCloseScenarioId } from '../data/dockflowData';

export interface DockHoverTooltip {
  index: number;
  name: string;
  hint: string;
  screenX: number;
  screenY: number;
}

export type ResolvedTheme = 'light' | 'dark';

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
  private uiListeners = new Set<StageListener>();
  /** Optional synchronous render hook so smoothScroll and WebGL render in the exact same RAF frame */
  public renderSync: (() => void) | null = null;

  public subscribe(fn: StageListener): () => void {
    this.listeners.add(fn);
    return () => {
      this.listeners.delete(fn);
    };
  }

  public subscribeUI(fn: StageListener): () => void {
    this.uiListeners.add(fn);
    return () => {
      this.uiListeners.delete(fn);
    };
  }

  public notify(): void {
    for (const fn of this.listeners) fn();
  }

  public notifyUI(): void {
    for (const fn of this.uiListeners) fn();
  }

  public update(partial: Partial<StageState>, emitUI = false): void {
    Object.assign(this.state, partial);
    this.notify();
    if (emitUI) this.notifyUI();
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
