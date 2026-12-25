import {
  ACESFilmicToneMapping,
  BoxGeometry,
  CanvasTexture,
  Color,
  DirectionalLight,
  EquirectangularReflectionMapping,
  FrontSide,
  Group,
  HemisphereLight,
  InstancedMesh,
  LinearFilter,
  LinearMipmapLinearFilter,
  Matrix4,
  Mesh,
  MeshBasicMaterial,
  MeshPhysicalMaterial,
  MeshStandardMaterial,
  Object3D,
  PCFShadowMap,
  PerspectiveCamera,
  PlaneGeometry,
  PMREMGenerator,
  Raycaster,
  Scene,
  ShadowMaterial,
  SphereGeometry,
  SRGBColorSpace,
  Vector2,
  Vector3,
  WebGLRenderer,
  type BufferGeometry,
  type Intersection,
  type Material,
  type Texture,
  type WebGLRenderTarget,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { DRACOLoader } from 'three/examples/jsm/loaders/DRACOLoader.js';
import { stageBridge, type DockHoverTooltip, type ResolvedTheme } from './stageBridge';
import { assetUrl } from '../utils/assetUrl';

type GpuTier = 'high' | 'balanced' | 'low';

export interface StageCallbacks {
  onHeroReady?: () => void;
  onContextLost?: () => void;
  onContextRestored?: () => void;
  onWebGLError?: () => void;
}

interface Telemetry {
  framesRendered: number;
  isRunning: boolean;
  lastFrameMs: number;
  dpr: number;
  drawCalls: number;
  triangles: number;
  gpuTier: GpuTier;
  gpuRenderer: string;
  modelsLoaded: string[];
}

interface SlotBox {
  top: number;
  bottom: number;
  left: number;
  right: number;
  width: number;
  height: number;
}

interface TargetPose {
  camX: number;
  camY: number;
  camZ: number;
  lookX: number;
  lookY: number;
  lookZ: number;
  viewOffsetX: number;
  viewOffsetY: number;
  stacked: boolean;
  activeSlotSec: number;
}

const DOCK_ICON_META = [
  { name: 'DockIcon_Finder', label: 'Finder', hint: 'Клик — фокус окна' },
  { name: 'DockIcon_Safari', label: 'Safari', hint: 'Обычное · ⌘Q при закрытии' },
  { name: 'DockIcon_DockFlow', label: 'DockFlow', hint: 'Клик — эффект Джинна' },
  { name: 'DockIcon_Code', label: 'Terminal', hint: 'Клик — переключить окно' },
  { name: 'DockIcon_Telegram', label: 'Telegram', hint: 'Исключение · работает в фоне' },
  { name: 'DockIcon_Music', label: 'Apple Music', hint: 'Исключение · работает в фоне' },
] as const;

declare global {
  interface Window {
    __DOCKFLOW_STAGE__?: {
      getTelemetry: () => Telemetry;
      setGenie: (v: number | null) => void;
    };
  }
}

function clamp(v: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, v));
}

function lerp(a: number, b: number, t: number): number {
  return a + (b - a) * t;
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const t = clamp((x - edge0) / (edge1 - edge0), 0, 1);
  return t * t * (3 - 2 * t);
}

function disposeMaterialAndTextures(mat: Material): void {
  const texKeys = [
    'map',
    'normalMap',
    'roughnessMap',
    'metalnessMap',
    'emissiveMap',
    'aoMap',
    'alphaMap',
    'clearcoatMap',
    'clearcoatRoughnessMap',
  ] as const;
  const record = mat as unknown as Record<string, unknown>;
  for (let i = 0; i < texKeys.length; i++) {
    const t = record[texKeys[i]] as Texture | null | undefined;
    if (t && typeof t.dispose === 'function') {
      t.dispose();
    }
  }
  mat.dispose();
}

function disposeObject3D(root: Object3D | null): void {
  if (!root) return;
  const geoms = new Set<BufferGeometry>();
  const mats = new Set<Material>();
  root.traverse((obj) => {
    if (obj instanceof Mesh) {
      if (obj.geometry) geoms.add(obj.geometry);
      if (Array.isArray(obj.material)) {
        for (let i = 0; i < obj.material.length; i++) mats.add(obj.material[i]);
      } else if (obj.material) {
        mats.add(obj.material);
      }
    }
  });
  for (const g of geoms) g.dispose();
  for (const m of mats) disposeMaterialAndTextures(m);
}

function createBakedContactShadowTexture(): CanvasTexture {
  const c = document.createElement('canvas');
  c.width = 256;
  c.height = 128;
  const ctx = c.getContext('2d')!;
  const g = ctx.createRadialGradient(128, 64, 14, 128, 64, 122);
  g.addColorStop(0, 'rgba(0, 0, 0, 0.42)');
  g.addColorStop(0.52, 'rgba(0, 0, 0, 0.16)');
  g.addColorStop(1, 'rgba(0, 0, 0, 0.0)');
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, 256, 128);
  const tex = new CanvasTexture(c);
  tex.needsUpdate = true;
  return tex;
}

/**
 * Adaptive-resolution procedural Genie window texture (flipY=false for glTF UVs -> upright titlebar).
 * Scales resolution by GPU tier / RAM so low-VRAM GPUs use 4x-16x less memory while desktop stays crisp.
 */
function createSolidGenieTexture(
  tier: GpuTier,
  isLowRam: boolean,
  isMobile: boolean,
  maxHardwareAniso: number
): CanvasTexture {
  const scale =
    tier === 'low' || isLowRam
      ? 0.75
      : tier === 'high' && !isMobile && window.innerWidth >= 1440
        ? 1.5
        : 1.0;

  const lw = 1024;
  const lh = 640;
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(lw * scale);
  canvas.height = Math.round(lh * scale);
  const ctx = canvas.getContext('2d')!;
  ctx.scale(scale, scale);

  ctx.fillStyle = '#f3f3f1';
  ctx.fillRect(0, 0, lw, lh);

  ctx.strokeStyle = '#d4d4d8';
  ctx.lineWidth = 4;
  ctx.strokeRect(2, 2, lw - 4, lh - 4);

  // macOS top titlebar
  ctx.fillStyle = '#141417';
  ctx.beginPath();
  ctx.roundRect(18, 16, lw - 36, 70, 18);
  ctx.fill();

  const dots: [number, string][] = [
    [54, '#FF5F56'],
    [86, '#FFBD2E'],
    [118, '#27C93F'],
  ];
  for (let i = 0; i < dots.length; i++) {
    const [cx, color] = dots[i];
    ctx.beginPath();
    ctx.arc(cx, 51, 10, 0, Math.PI * 2);
    ctx.fillStyle = color;
    ctx.fill();
  }

  ctx.fillStyle = '#2a2a30';
  ctx.beginPath();
  ctx.roundRect(lw * 0.37, 39, lw * 0.26, 24, 12);
  ctx.fill();

  // Sidebar
  ctx.fillStyle = '#e7e7ea';
  ctx.beginPath();
  ctx.roundRect(22, 104, 236, lh - 126, 18);
  ctx.fill();

  for (let i = 0; i < 4; i++) {
    ctx.fillStyle = i === 0 ? '#141417' : '#d2d2d6';
    ctx.beginPath();
    ctx.roundRect(40, 128 + i * 54, 200, 34, 10);
    ctx.fill();
  }

  // Main content canvas
  ctx.fillStyle = '#ececef';
  ctx.beginPath();
  ctx.roundRect(276, 104, lw - 298, lh - 126, 18);
  ctx.fill();

  ctx.fillStyle = '#111113';
  ctx.beginPath();
  ctx.roundRect(312, 140, 320, 26, 12);
  ctx.fill();

  const widths = [520, 440, 360];
  for (let idx = 0; idx < widths.length; idx++) {
    ctx.fillStyle = idx === 0 ? '#b8b8be' : '#ccced3';
    ctx.beginPath();
    ctx.roundRect(312, 198 + idx * 44, widths[idx], 14, 7);
    ctx.fill();
  }

  ctx.fillStyle = '#141417';
  ctx.beginPath();
  ctx.roundRect(312, 362, 610, 212, 18);
  ctx.fill();

  ctx.fillStyle = '#e4e4e7';
  ctx.beginPath();
  ctx.roundRect(344, 398, 220, 18, 9);
  ctx.fill();

  ctx.fillStyle = '#52525b';
  ctx.beginPath();
  ctx.roundRect(344, 434, 360, 12, 6);
  ctx.fill();

  const tex = new CanvasTexture(canvas);
  tex.flipY = false;
  tex.colorSpace = SRGBColorSpace;
  tex.generateMipmaps = true;
  tex.minFilter = LinearMipmapLinearFilter;
  tex.magFilter = LinearFilter;
  const anisoCap = tier === 'low' || isLowRam ? 2 : tier === 'balanced' || isMobile ? 4 : 8;
  tex.anisotropy = Math.min(anisoCap, maxHardwareAniso);
  tex.needsUpdate = true;
  return tex;
}

/**
 * Pure C2-continuous Quintic S-curve macOS Genie funnel deformation on GPU.
 * Optimized with closed-form analytic normal Jacobian: 1 single evaluation per vertex
 * instead of 5x finite-difference + mat3 inverse (-80% vertex ALU on Intel/AMD/Adreno/Mali!).
 */
function attachSmoothGpuGenieShader(
  mat: MeshStandardMaterial,
  progressUniform: { value: number }
): void {
  const genieHelperGLSL = `
    uniform float uGenieProgress;

    float quinticSmooth(float x) {
      float t = clamp(x, 0.0, 1.0);
      return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
    }

    float quinticDeriv(float x) {
      if (x <= 0.0 || x >= 1.0) return 0.0;
      float t = x;
      return 30.0 * t * t * (1.0 - t) * (1.0 - t);
    }

    void evalGeniePosAndNormal(vec3 p, vec3 n, float prog, out vec3 outPos, out vec3 outN) {
      // glTF local axes from Blender (+90 deg X): p.x = width, p.y = thickness, p.z = -height
      float W = 3.24;
      float H = 2.04;
      float targetX = -0.61;
      float targetUp = -1.78;
      float spanUp = H * 0.5 - targetUp;

      float halfW = W * 0.5;
      float u = p.x / halfW;
      float up = -p.z;
      float v = clamp((up + H * 0.5) / H, 0.0, 1.0);

      float tFunnel = quinticSmooth(prog / 0.44);
      float tBot = quinticSmooth(prog / 0.52);
      float tTop = quinticSmooth((prog - 0.14) / 0.86);

      float curBot = mix(-H * 0.5, targetUp, tBot);
      float curTop = mix(H * 0.5, targetUp + 0.05, tTop);
      float newUp = mix(curBot, curTop, v);
      float dNewUp_dz = -(curTop - curBot) / H;

      float hRaw = (newUp - targetUp) / spanUp;
      float h = clamp(hRaw, 0.0, 1.0);
      float s = quinticSmooth(h);
      float ds_dh = quinticDeriv(hRaw);
      float ds_dz = ds_dh * (dNewUp_dz / spanUp);

      float neckW = 0.092;
      float widthFactor = mix(1.0, mix(neckW, 1.0, s), tFunnel);
      float dw_dz = tFunnel * (1.0 - neckW) * ds_dz;

      float cx = targetX * (1.0 - s) * tFunnel;
      float dcx_dz = -targetX * tFunnel * ds_dz;

      float nx = cx + p.x * widthFactor;
      float bowAmp = tFunnel * (1.0 - tTop * 0.7) * 0.15;
      float bow = sin(h * 3.14159265) * bowAmp;
      float dbow_dz = cos(h * 3.14159265) * 3.14159265 * (dNewUp_dz / spanUp) * bowAmp;

      float tScale = 0.28 + 0.72 * widthFactor;
      float ny = p.y * tScale - bow - tTop * 0.05;
      float nz = -newUp;

      outPos = vec3(nx, ny, nz);

      // Exact inverse-transpose of upper-triangular Jacobian J:
      // J = [[w, 0, j02], [0, tScale, j12], [0, 0, j22]]
      float j00 = max(0.05, widthFactor);
      float j11 = max(0.05, tScale);
      float j22 = max(0.05, -dNewUp_dz);
      float j02 = dcx_dz + p.x * dw_dz;
      float j12 = p.y * 0.72 * dw_dz - dbow_dz;

      vec3 adjN = vec3(
        n.x / j00,
        n.y / j11,
        (n.z - (j02 / j00) * n.x - (j12 / j11) * n.y) / j22
      );
      outN = normalize(mix(n, normalize(adjN), smoothstep(0.0, 0.08, prog)));
    }
  `;

  mat.customProgramCacheKey = () => 'dockflow-genie-analytic-v2';
  mat.onBeforeCompile = (shader) => {
    shader.uniforms.uGenieProgress = progressUniform;
    shader.vertexShader = genieHelperGLSL + shader.vertexShader;

    shader.vertexShader = shader.vertexShader.replace(
      '#include <beginnormal_vertex>',
      `
      vec3 genieTransformedPos = vec3(position);
      vec3 objectNormal = vec3(normal);
      if (uGenieProgress > 0.0005) {
        evalGeniePosAndNormal(position, normal, uGenieProgress, genieTransformedPos, objectNormal);
      }
      `
    );

    shader.vertexShader = shader.vertexShader.replace(
      '#include <begin_vertex>',
      `
      vec3 transformed = genieTransformedPos;
      `
    );
  };
}

function isInteractiveDOMTarget(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  return Boolean(
    target.closest(
      'button, a, input, select, textarea, label, [role="tab"], [role="button"], .control-card, .top-nav, .volumetric-panel, .feature-band, .hero-copy, .stage-panel, .download-content, .live-popover'
    )
  );
}

export class DockFlowStage {
  private canvas: HTMLCanvasElement;
  private renderer!: WebGLRenderer;
  private scene!: Scene;
  private camera!: PerspectiveCamera;
  private envLightRT: WebGLRenderTarget | null = null;
  private envDarkRT: WebGLRenderTarget | null = null;
  private envLoadingLight = false;
  private envLoadingDark = false;
  private dracoLoader: DRACOLoader | null = null;
  private gltfLoader: GLTFLoader | null = null;
  private activeGlbLoads = 0;

  private gpuTier: GpuTier = 'balanced';
  private gpuRendererName = 'unknown';
  private isLowRam = false;
  private isLowCpu = false;
  private isMobile = false;
  private saveData = false;
  private contextLost = false;
  private canvasHidden = false;

  private shadowFloorMesh: Mesh | null = null;
  private bakedShadowTex: CanvasTexture | null = null;
  private bakedShadowMat: MeshBasicMaterial | null = null;
  private bakedShadowPlane: Mesh | null = null;
  private lastShadowUpdateAt = 0;
  private lastDowngradeAt = 0;
  private slowFrameStreak = 0;
  private consecutiveFrames = 0;
  private emaRenderMs = 1.0;
  private emaIntervalMs = 16.6;

  private raycaster = new Raycaster();
  private raycastHits: Intersection[] = [];
  private pointerNDC = new Vector2(-10, -10);
  private iconHitProxies: Mesh[] = [];
  private hoveredIconIdx = -1;
  private iconScales = [1, 1, 1, 1, 1, 1];
  private iconLiftY = [0, 0, 0, 0, 0, 0];
  private iconBounce = [0, 0, 0, 0, 0, 0];
  private tempVec3 = new Vector3();
  private tempMat4 = new Matrix4();
  private tempColor = new Color();
  private tempScaleVec = new Vector3();

  private worldRoot = new Group();
  private stageGroup: Group | null = null;
  private dockRoot: Object3D | null = null;
  private winPrimary: Object3D | null = null;
  private winSecondary: Object3D | null = null;
  private winTertiary: Object3D | null = null;
  private dockDotInstanced: InstancedMesh | null = null;
  private dockDotBasePos: Vector3[] = [];
  private dockDotVisualState = [-1, -1, -1, -1, -1, -1];
  private dockIcons: Object3D[] = [];

  private genieGroup: Group | null = null;
  private genieMesh: Mesh | null = null;
  private genieTexture: CanvasTexture | null = null;
  private genieProgressUniform = { value: 0 };
  private genieRequested = false;

  private iconGroup: Group | null = null;
  private iconRequested = false;

  private hemiLight!: HemisphereLight;
  private keyLight!: DirectionalLight;
  private leftFillLight!: DirectionalLight;
  private rimLight!: DirectionalLight;
  private shadowFloorMat!: ShadowMaterial;
  private appliedTheme: ResolvedTheme | null = null;

  private rafId: number | null = null;
  private resizeRafId = 0;
  private roRafId = 0;
  private disposed = false;
  private isVisible = true;
  private reducedMotion = false;
  private introProgress = 0;
  private introActive = true;
  private introStartTime = 0;
  private lastTickTime = 0;
  private fpsFrameCount = 0;
  private fpsSampleStart = 0;
  private measuredFps = 60;
  private detectedHz = 60;
  private hzDeltas: number[] = [];
  private lastAttrSync = 0;

  private viewW = Math.max(1, window.innerWidth);
  private viewH = Math.max(1, window.innerHeight);

  // Coalesced pointer state (O(1) on 1000-4000Hz gaming mice; raycast runs <= 1x/frame)
  private pendingClientX = -9999;
  private pendingClientY = -9999;
  private pendingPtrX = 0;
  private pendingPtrY = 0;
  private pendingPtrTarget: EventTarget | null = null;
  private pendingPtrTouch = false;
  private pointerDirty = false;
  private lastRaycastAt = 0;
  private lastBodyCursor = '';
  private lastTipIdx = -1;
  private lastTipX = -9999;
  private lastTipY = -9999;

  private cur = {
    section: 0,
    pointerX: 0,
    pointerY: 0,
    genie: 0,
    smartClosed: 0,
    smartIsExcluded: 0,
    hapticPulse: 0,
    focusShiftX: 0,
    dragRotX: 0,
    dragRotY: 0,
    stageDragX: 0,
    stageDragY: 0,
    viewOffsetX: 0,
    viewOffsetY: 0,
    camX: 0.0,
    camY: 0.52,
    camZ: 12.6,
    lookX: 0.0,
    lookY: -0.05,
    lookZ: 0.0,
  };

  private targetPose: TargetPose = {
    camX: 0,
    camY: 0.52,
    camZ: 12.6,
    lookX: 0,
    lookY: 0,
    lookZ: 0,
    viewOffsetX: 0,
    viewOffsetY: 0,
    stacked: false,
    activeSlotSec: 0,
  };
  private frameMaxDelta = 0;

  private targetStageDragX = 0;
  private targetStageDragY = 0;
  private draggingStage = false;
  private pointerDownOnStage = false;
  private pendingMonolithPress = false;
  private draggingMonolith = false;
  private dragPointerIsTouch = false;
  private pointerMovedDuringDrag = false;
  private dragStartX = 0;
  private dragStartY = 0;
  private dragBaseY = 0;
  private dragBaseX = 0;

  private slotElements: Partial<Record<0 | 1 | 2 | 5, HTMLElement | null>> = {};
  private slotLayoutCache: Partial<
    Record<0 | 1 | 2 | 5, { docTop: number; left: number; width: number; height: number }>
  > = {};
  private slotBoxScratch: SlotBox = { top: 0, bottom: 0, left: 0, right: 0, width: 0, height: 0 };
  private slotCacheValid = false;
  private lastAppliedOffsetX = 99999;
  private lastAppliedOffsetY = 99999;
  private lastAppliedViewW = 0;
  private lastAppliedViewH = 0;
  private scrollActiveUntil = 0;
  private lastShadowKeyX = 999;
  private lastShadowGenie = -1;
  private lastShadowClosed = -1;

  private lastPulseSeen = 0;
  private lastBounceSeq = 0;
  private unsubscribeBridge: (() => void) | null = null;
  private resizeObserver: ResizeObserver | null = null;
  private callbacks: StageCallbacks;

  private telemetry: Telemetry = {
    framesRendered: 0,
    isRunning: false,
    lastFrameMs: 0,
    dpr: 1,
    drawCalls: 0,
    triangles: 0,
    gpuTier: 'balanced',
    gpuRenderer: 'unknown',
    modelsLoaded: [],
  };

  constructor(canvas: HTMLCanvasElement, callbacks: StageCallbacks = {}) {
    this.canvas = canvas;
    this.callbacks = callbacks;
    this.reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (this.reducedMotion) {
      this.introProgress = 1;
      this.introActive = false;
    }

    const ua = navigator.userAgent || '';
    const mem = (navigator as Navigator & { deviceMemory?: number }).deviceMemory;
    const cores = navigator.hardwareConcurrency || 4;
    const conn = (navigator as Navigator & { connection?: { saveData?: boolean } }).connection;
    this.isLowRam = typeof mem === 'number' && mem <= 4;
    this.isLowCpu = cores <= 4;
    this.isMobile =
      /Android|iPhone|iPad|iPod/i.test(ua) ||
      (navigator.maxTouchPoints > 1 && window.innerWidth <= 1024);
    this.saveData = Boolean(conn?.saveData);

    try {
      this.initRenderer();
    } catch {
      this.callbacks.onWebGLError?.();
      return;
    }

    this.initScene();
    this.bindEvents();
    this.loadHeroAssets();

    if (import.meta.env.DEV) {
      window.__DOCKFLOW_STAGE__ = {
        getTelemetry: () => ({ ...this.telemetry }),
        setGenie: (v) => {
          const safe =
            v === null
              ? null
              : typeof v === 'number' && Number.isFinite(v)
                ? clamp(v, 0, 1)
                : null;
          if (safe !== null) this.ensureGenieLoaded();
          stageBridge.update({ genieManualTarget: safe }, 'genie');
        },
      };
    }
  }

  private detectGpuProfile(gl: WebGLRenderingContext | WebGL2RenderingContext): {
    tier: GpuTier;
    rendererName: string;
    preferLiteBackdrop: boolean;
    preferLowCss: boolean;
  } {
    let raw = '';
    try {
      const dbg = gl.getExtension('WEBGL_debug_renderer_info');
      if (dbg) raw = String(gl.getParameter(dbg.UNMASKED_RENDERER_WEBGL) || '');
      if (!raw) raw = String(gl.getParameter(gl.RENDERER) || '');
    } catch {
      raw = '';
    }

    const maxTexSize = Number(gl.getParameter(gl.MAX_TEXTURE_SIZE) || 8192);
    const lower = raw.toLowerCase();
    const ua = navigator.userAgent || '';
    const isLinux = /Linux/i.test(ua) && !/Android/i.test(ua);
    const isWindows = /Windows/i.test(ua);
    const isApple = /Mac|iPhone|iPad/i.test(navigator.platform || ua);
    const mem = (navigator as Navigator & { deviceMemory?: number }).deviceMemory;
    const cores = navigator.hardwareConcurrency || 4;

    const isSoftware =
      /swiftshader|llvmpipe|softpipe|basic render|virtualbox|vmware|svga3d|subzero|angle.*warp/i.test(
        lower
      );
    const isBudgetMobileGpu =
      /mali-t|mali-g[356]\d|adreno.*(5\d{2}|6[0-3]\d)|powervr|imgtec/i.test(lower);

    if (
      isSoftware ||
      isBudgetMobileGpu ||
      maxTexSize <= 4096 ||
      (typeof mem === 'number' && mem <= 2) ||
      cores <= 2
    ) {
      return {
        tier: 'low',
        rendererName: raw || 'low-tier',
        preferLiteBackdrop: true,
        preferLowCss: isSoftware || (typeof mem === 'number' && mem <= 2) || cores <= 2,
      };
    }

    const isAppleSiliconDesktop = /apple gpu|apple m\d/i.test(lower) && !this.isMobile;
    const isDiscreteFast =
      /rtx\s*[2-9]\d{3}|rtx\s*a\d+|gtx\s*16\d{2}|gtx\s*10[6-8]0|rx\s*[5-9]\d{3}|radeon\s*pro|radeon\s*vii|radeon\s*[678]80m|radeon\s*890m|intel.*arc|quadro|titan|a[2-6]000/i.test(
        lower
      );
    const isIntegratedOrMesa =
      /intel.*(uhd|hd graphics|iris|alder|raptor|meteor|lunar|xe)|vega|renoir|cezanne|rembrandt|phoenix|barcelo|lucien|mesa|radv|radeonsi|nouveau|mali|adreno/i.test(
        lower
      );

    if (this.isLowRam || this.isLowCpu) {
      return {
        tier: 'balanced',
        rendererName: raw || 'low-mem-cpu',
        preferLiteBackdrop: true,
        preferLowCss: false,
      };
    }

    if (this.isMobile) {
      // iOS Apple GPU & flagship Android Adreno/Mali run smoothly in balanced tier with perf-lite CSS
      return {
        tier: 'balanced',
        rendererName: raw || 'mobile-gpu',
        preferLiteBackdrop: true,
        preferLowCss: false,
      };
    }

    if (isAppleSiliconDesktop) {
      return { tier: 'high', rendererName: raw, preferLiteBackdrop: false, preferLowCss: false };
    }
    if (isDiscreteFast && !isLinux) {
      return { tier: 'high', rendererName: raw, preferLiteBackdrop: false, preferLowCss: false };
    }
    if (isDiscreteFast && isLinux) {
      return { tier: 'high', rendererName: raw, preferLiteBackdrop: true, preferLowCss: false };
    }
    if (isIntegratedOrMesa || isLinux || isWindows || !isApple) {
      return {
        tier: 'balanced',
        rendererName: raw || 'integrated',
        preferLiteBackdrop: true,
        preferLowCss: false,
      };
    }
    return {
      tier: 'balanced',
      rendererName: raw || 'standard',
      preferLiteBackdrop: false,
      preferLowCss: false,
    };
  }

  private computeTargetDpr(): number {
    const rawDpr = window.devicePixelRatio || 1;
    const isLarge = this.viewW >= 1920 || this.viewH >= 1100;
    const isUltra4K = this.viewW >= 2560 || this.viewH >= 1440;

    if (this.gpuTier === 'low') return Math.min(rawDpr, this.isMobile ? 1.25 : 1.0);
    if (this.isLowRam) return Math.min(rawDpr, 1.25);

    if (this.gpuTier === 'balanced') {
      const cap = this.isMobile
        ? 1.75
        : isUltra4K
          ? 1.15
          : isLarge
            ? 1.35
            : 1.5;
      return Math.min(rawDpr, cap);
    }

    const cap = this.isMobile ? 2.0 : isUltra4K && this.detectedHz >= 115 ? 1.5 : 2.0;
    return Math.min(rawDpr, cap);
  }

  private applyQualityTier(tier: GpuTier, enableLiteBackdrop: boolean, enableLowCss = false): void {
    this.gpuTier = tier;
    this.telemetry.gpuTier = tier;
    if (enableLiteBackdrop) document.documentElement.classList.add('perf-lite');
    if (enableLowCss) document.documentElement.classList.add('perf-low');

    if (this.renderer) {
      const nextDpr = this.computeTargetDpr();
      if (Math.abs(nextDpr - this.telemetry.dpr) > 0.01) {
        this.telemetry.dpr = nextDpr;
        this.renderer.setPixelRatio(nextDpr);
        this.renderer.setSize(this.viewW, this.viewH, false);
      }

      const allowShadows = tier !== 'low' && !this.isLowRam;
      this.renderer.shadowMap.enabled = allowShadows;
      if (this.keyLight) {
        this.keyLight.castShadow = allowShadows;
        if (!allowShadows) {
          this.keyLight.shadow.map?.dispose();
          this.keyLight.shadow.map = null;
          if (this.shadowFloorMesh) this.shadowFloorMesh.visible = false;
        } else {
          const desiredRes = tier === 'high' && !this.isMobile ? 1024 : 512;
          if (this.keyLight.shadow.mapSize.width !== desiredRes) {
            this.keyLight.shadow.map?.dispose();
            this.keyLight.shadow.map = null;
            this.keyLight.shadow.mapSize.set(desiredRes, desiredRes);
          }
          this.renderer.shadowMap.needsUpdate = true;
        }
      }
    }
    this.syncCanvasAttributes(true);
  }

  private getSlotEl(sec: 0 | 1 | 2 | 5): HTMLElement | null {
    const cached = this.slotElements[sec];
    if (cached && cached.isConnected) return cached;
    const selector =
      sec === 0
        ? '#hero .hero-stage-spacer'
        : sec === 1
          ? '#genie .stage-viewport-slot'
          : sec === 2
            ? '#smart-close .stage-viewport-slot'
            : '#download .download-sculpture-slot';
    const el = document.querySelector<HTMLElement>(selector);
    this.slotElements[sec] = el;
    return el;
  }

  private refreshSlotCache(): void {
    const scrollY = window.scrollY;
    const keys: Array<0 | 1 | 2 | 5> = [0, 1, 2, 5];
    let foundAny = false;
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const el = this.getSlotEl(k);
      if (!el) continue;
      const r = el.getBoundingClientRect();
      if (r.width > 20 && r.height > 20) {
        this.slotLayoutCache[k] = {
          docTop: r.top + scrollY,
          left: r.left,
          width: r.width,
          height: r.height,
        };
        foundAny = true;
      }
    }
    this.slotCacheValid = foundAny;
  }

  private fillSlotViewportBox(sec: 0 | 1 | 2 | 5): SlotBox | null {
    if (!this.slotCacheValid) this.refreshSlotCache();
    const cached = this.slotLayoutCache[sec];
    if (!cached) return null;
    const top = cached.docTop - window.scrollY;
    const b = this.slotBoxScratch;
    b.top = top;
    b.bottom = top + cached.height;
    b.left = cached.left;
    b.right = cached.left + cached.width;
    b.width = cached.width;
    b.height = cached.height;
    return b;
  }

  private isStackedLayout(w: number, h: number): boolean {
    const aspect = w / Math.max(1, h);
    if (h <= 540 && aspect >= 1.15) return false;
    return w <= 1024 || aspect < 1.05;
  }

  private isStageHidden(sec: number): boolean {
    return sec >= 2.95 && sec <= 4.30 && stageBridge.state.genieManualTarget === null;
  }

  private isPointInActiveSlot(clientX: number, clientY: number, pad: number): boolean {
    const stacked = this.isStackedLayout(this.viewW, this.viewH);
    if (stacked) {
      const bandH = this.viewW <= 768 ? clamp(this.viewH * 0.36, 230, 320) : clamp(this.viewH * 0.36, 260, 370);
      return clientY >= 40 && clientY <= bandH + 64 + pad;
    }
    const s = this.cur.section;
    const targetSec: 0 | 1 | 2 | 5 = s < 0.55 ? 0 : s < 1.55 ? 1 : s < 3.4 ? 2 : 5;
    const box = this.fillSlotViewportBox(targetSec);
    if (!box) return false;
    return (
      clientX >= box.left - pad &&
      clientX <= box.right + pad &&
      clientY >= 48 &&
      clientY <= this.viewH
    );
  }

  private applyCameraViewOffset(w: number, h: number, ox: number, oy: number): void {
    if (
      Math.abs(ox - this.lastAppliedOffsetX) < 0.005 &&
      Math.abs(oy - this.lastAppliedOffsetY) < 0.005 &&
      w === this.lastAppliedViewW &&
      h === this.lastAppliedViewH
    ) {
      return;
    }
    this.lastAppliedOffsetX = ox;
    this.lastAppliedOffsetY = oy;
    this.lastAppliedViewW = w;
    this.lastAppliedViewH = h;
    this.camera.setViewOffset(w, h, ox, oy, w, h);
  }

  private computeAdaptiveFov(aspect: number): number {
    if (aspect < 0.65) return 44;
    if (aspect < 0.85) return 40;
    if (aspect < 1.05) return 38;
    if (this.viewH <= 540 && aspect >= 1.15) return 36;
    return 34;
  }

  private setBodyCursor(next: string): void {
    if (next !== this.lastBodyCursor) {
      this.lastBodyCursor = next;
      document.body.style.cursor = next;
    }
  }

  private initRenderer(): void {
    const mem = (navigator as Navigator & { deviceMemory?: number }).deviceMemory;
    const ultraLowRam = typeof mem === 'number' && mem <= 2;

    const renderer = new WebGLRenderer({
      canvas: this.canvas,
      antialias: !ultraLowRam && !this.reducedMotion,
      alpha: true,
      powerPreference: ultraLowRam || this.isLowCpu ? 'default' : 'high-performance',
      stencil: false,
      preserveDrawingBuffer: false,
    });

    const profile = this.detectGpuProfile(renderer.getContext());
    this.gpuTier = profile.tier;
    this.gpuRendererName = profile.rendererName;
    this.telemetry.gpuTier = profile.tier;
    this.telemetry.gpuRenderer = profile.rendererName.slice(0, 64);

    if (profile.preferLiteBackdrop) {
      document.documentElement.classList.add('perf-lite');
    } else if (profile.tier === 'high' && !this.isMobile) {
      // High-end Apple Silicon / Windows discrete RTX/RX: allow light frosted blur unless reduced-transparency
      const reducedTrans = window.matchMedia('(prefers-reduced-transparency: reduce)').matches;
      if (!reducedTrans && !this.reducedMotion) {
        document.documentElement.classList.remove('perf-lite');
      }
    }
    if (profile.preferLowCss) {
      document.documentElement.classList.add('perf-low');
    }

    const dpr = this.computeTargetDpr();
    this.telemetry.dpr = dpr;
    renderer.setPixelRatio(dpr);
    renderer.setSize(this.viewW, this.viewH, false);
    const allowShadows = this.gpuTier !== 'low' && !this.isLowRam;
    renderer.shadowMap.enabled = allowShadows;
    renderer.shadowMap.type = PCFShadowMap;
    renderer.shadowMap.autoUpdate = false;
    renderer.shadowMap.needsUpdate = allowShadows;
    renderer.toneMapping = ACESFilmicToneMapping;
    renderer.toneMappingExposure = 0.96;
    renderer.outputColorSpace = SRGBColorSpace;
    this.renderer = renderer;
  }

  private initScene(): void {
    this.scene = new Scene();
    const aspect = this.viewW / this.viewH;
    this.camera = new PerspectiveCamera(this.computeAdaptiveFov(aspect), aspect, 0.1, 50);

    const initialPose = this.computeTargetPose(0);
    this.cur.camX = initialPose.camX;
    this.cur.camY = initialPose.camY;
    this.cur.camZ = initialPose.camZ + (this.reducedMotion ? 0 : 0.8);
    this.cur.lookX = initialPose.lookX;
    this.cur.lookY = initialPose.lookY;
    this.cur.lookZ = initialPose.lookZ;
    this.cur.viewOffsetX = initialPose.viewOffsetX;
    this.cur.viewOffsetY = initialPose.viewOffsetY;
    this.applyCameraViewOffset(this.viewW, this.viewH, this.cur.viewOffsetX, this.cur.viewOffsetY);
    this.camera.position.set(this.cur.camX, this.cur.camY, this.cur.camZ);
    this.camera.lookAt(this.cur.lookX, this.cur.lookY, this.cur.lookZ);
    this.scene.add(this.worldRoot);

    this.hemiLight = new HemisphereLight(0xffffff, 0xa8a8b2, 0.72);
    this.scene.add(this.hemiLight);

    const allowShadows = this.gpuTier !== 'low' && !this.isLowRam;
    this.keyLight = new DirectionalLight(0xffffff, 2.0);
    this.keyLight.position.set(3.2, 7.2, 5.8);
    this.keyLight.castShadow = allowShadows;
    const shadowRes = this.gpuTier === 'high' && !this.isMobile ? 1024 : 512;
    this.keyLight.shadow.mapSize.set(shadowRes, shadowRes);
    this.keyLight.shadow.camera.near = 1.0;
    this.keyLight.shadow.camera.far = 20.0;
    this.keyLight.shadow.camera.left = -5.2;
    this.keyLight.shadow.camera.right = 5.2;
    this.keyLight.shadow.camera.top = 4.6;
    this.keyLight.shadow.camera.bottom = -4.2;
    this.keyLight.shadow.bias = -0.0007;
    this.keyLight.shadow.normalBias = 0.025;
    this.scene.add(this.keyLight);

    this.leftFillLight = new DirectionalLight(0xf2f2f5, 0.75);
    this.leftFillLight.position.set(-6.2, 2.2, 3.0);
    this.scene.add(this.leftFillLight);

    this.rimLight = new DirectionalLight(0xffffff, 1.05);
    this.rimLight.position.set(-2.0, 4.5, -5.5);
    this.scene.add(this.rimLight);

    this.shadowFloorMat = new ShadowMaterial({ opacity: 0.16 });
    const floor = new Mesh(new PlaneGeometry(18, 12), this.shadowFloorMat);
    floor.rotation.x = -Math.PI / 2;
    floor.position.set(0, -1.46, 0);
    floor.receiveShadow = allowShadows;
    floor.visible = allowShadows;
    this.shadowFloorMesh = floor;
    this.worldRoot.add(floor);

    this.bakedShadowTex = createBakedContactShadowTexture();
    this.bakedShadowMat = new MeshBasicMaterial({
      map: this.bakedShadowTex,
      transparent: true,
      opacity: 0.42,
      depthWrite: false,
    });
    const bakedPlane = new Mesh(new PlaneGeometry(6.8, 2.5), this.bakedShadowMat);
    bakedPlane.rotation.x = -Math.PI / 2;
    bakedPlane.position.set(0, -1.455, 0.05);
    this.bakedShadowPlane = bakedPlane;
    this.worldRoot.add(bakedPlane);
  }

  private ensureLoaders(): GLTFLoader {
    if (this.gltfLoader) return this.gltfLoader;
    const draco = new DRACOLoader();
    draco.setDecoderPath(assetUrl('draco/'));
    draco.setDecoderConfig({ type: 'wasm' });
    draco.setWorkerLimit(1);
    const gltf = new GLTFLoader();
    gltf.setDRACOLoader(draco);
    this.dracoLoader = draco;
    this.gltfLoader = gltf;
    return gltf;
  }

  /** Releases 20-40 MB of Draco WASM worker RAM immediately once active GLB loads finish. */
  private releaseLoadersIfIdle(): void {
    if (this.activeGlbLoads > 0) return;
    if (this.dracoLoader) {
      this.dracoLoader.dispose();
      this.dracoLoader = null;
    }
    this.gltfLoader = null;
  }

  /** Lazy-loads & bakes ONLY the requested theme's env map, then immediately frees PMREMGenerator FBO. */
  private ensureThemeEnvLoaded(theme: ResolvedTheme): void {
    if (this.disposed || this.contextLost) return;
    if (theme === 'dark') {
      if (this.envDarkRT || this.envLoadingDark) return;
      this.envLoadingDark = true;
    } else {
      if (this.envLightRT || this.envLoadingLight) return;
      this.envLoadingLight = true;
    }

    const url = assetUrl(theme === 'dark' ? 'assets/studio-env-dark.webp' : 'assets/studio-env.webp');
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.decoding = 'async';
    img.onload = () => {
      if (theme === 'dark') this.envLoadingDark = false;
      else this.envLoadingLight = false;
      if (this.disposed || this.contextLost) return;

      const tex = new CanvasTexture(img);
      tex.mapping = EquirectangularReflectionMapping;
      tex.colorSpace = SRGBColorSpace;
      tex.needsUpdate = true;

      const pmrem = new PMREMGenerator(this.renderer);
      const rt = pmrem.fromEquirectangular(tex);
      tex.dispose();
      pmrem.dispose();

      if (theme === 'dark') {
        this.envDarkRT?.dispose();
        this.envDarkRT = rt;
        if (this.isLowRam && this.envLightRT) {
          this.envLightRT.dispose();
          this.envLightRT = null;
        }
      } else {
        this.envLightRT?.dispose();
        this.envLightRT = rt;
        if (this.isLowRam && this.envDarkRT) {
          this.envDarkRT.dispose();
          this.envDarkRT = null;
        }
      }
      this.applyThemeLook(stageBridge.state.theme, true);
      this.wake();
    };
    img.onerror = () => {
      if (theme === 'dark') this.envLoadingDark = false;
      else this.envLoadingLight = false;
    };
    img.src = url;
  }

  private loadHeroAssets(): void {
    this.ensureThemeEnvLoaded(stageBridge.state.theme);

    const loader = this.ensureLoaders();
    this.activeGlbLoads += 1;
    loader.load(
      assetUrl('models/dockflow-stage.glb'),
      (gltf) => {
        this.activeGlbLoads = Math.max(0, this.activeGlbLoads - 1);
        if (this.disposed) {
          disposeObject3D(gltf.scene);
          this.releaseLoadersIfIdle();
          return;
        }
        const root = gltf.scene;
        this.tuneSolidMaterials(root);
        this.stageGroup = root;
        this.worldRoot.add(root);

        this.dockRoot = root.getObjectByName('Dock_Root') || null;
        this.winPrimary = root.getObjectByName('Window_Primary') || null;
        this.winSecondary = root.getObjectByName('Window_Secondary') || null;
        this.winTertiary = root.getObjectByName('Window_Tertiary') || null;

        // Replace 6 high-poly Dock_Dot meshes (5,712 tris, 6 draw calls) with 1 InstancedMesh (840 tris, 1 draw call!)
        this.dockDotBasePos = [];
        for (let i = 0; i < 6; i++) {
          const dot = root.getObjectByName(`Dock_Dot_${i}`) as Mesh | undefined;
          if (dot) {
            this.dockDotBasePos.push(dot.position.clone());
            dot.visible = false;
            dot.parent?.remove(dot);
            disposeObject3D(dot);
          }
        }
        if (this.dockDotBasePos.length > 0 && this.dockRoot) {
          const dotGeo = new SphereGeometry(0.038, 10, 8);
          const dotMat = new MeshStandardMaterial({
            color: 0xffffff,
            roughness: 0.28,
            metalness: 0.12,
          });
          const inst = new InstancedMesh(dotGeo, dotMat, this.dockDotBasePos.length);
          inst.castShadow = false;
          inst.receiveShadow = false;
          this.dockRoot.add(inst);
          this.dockDotInstanced = inst;
          this.dockDotVisualState.fill(-1);
        }

        // Build 6 lightweight BoxGeometry hit proxies (72 tris total vs ~14,000 tris -> ~200x faster raycast!)
        this.dockIcons = [];
        this.iconHitProxies = [];
        const hitGeo = new BoxGeometry(0.64, 0.64, 0.28);
        const hitMat = new MeshBasicMaterial({ visible: false });
        for (let idx = 0; idx < DOCK_ICON_META.length; idx++) {
          const iconObj = root.getObjectByName(DOCK_ICON_META[idx].name);
          if (iconObj) {
            iconObj.userData.baseY = iconObj.position.y;
            iconObj.userData.dockIndex = idx;
            const proxy = new Mesh(hitGeo, hitMat);
            proxy.userData.dockIndex = idx;
            proxy.castShadow = false;
            proxy.receiveShadow = false;
            iconObj.add(proxy);
            this.iconHitProxies.push(proxy);
            this.dockIcons.push(iconObj);
          }
        }

        this.applyThemeLook(stageBridge.state.theme, true);
        if (this.renderer.shadowMap.enabled) {
          this.renderer.shadowMap.needsUpdate = true;
        }
        this.telemetry.modelsLoaded.push('dockflow-stage.glb');
        this.callbacks.onHeroReady?.();
        this.releaseLoadersIfIdle();
        this.wake();

        // Check if user already scrolled near Genie or Download while Hero loaded
        this.maybeTriggerLazyModels(stageBridge.state.scrollSection);
      },
      undefined,
      () => {
        this.activeGlbLoads = Math.max(0, this.activeGlbLoads - 1);
        this.releaseLoadersIfIdle();
        this.callbacks.onWebGLError?.();
      }
    );
  }

  private maybeTriggerLazyModels(sec: number): void {
    if (this.disposed || this.saveData) return;
    if (!this.genieRequested && (sec >= 0.22 || stageBridge.state.genieManualTarget !== null)) {
      this.ensureGenieLoaded();
    }
    if (!this.iconRequested && sec >= 2.5) {
      this.ensureIconLoaded();
    }
  }

  private ensureGenieLoaded(): void {
    if (this.genieRequested || this.disposed) return;
    this.genieRequested = true;

    const loader = this.ensureLoaders();
    this.activeGlbLoads += 1;
    loader.load(
      assetUrl('models/genie-window.glb'),
      (gltf) => {
        this.activeGlbLoads = Math.max(0, this.activeGlbLoads - 1);
        if (this.disposed) {
          disposeObject3D(gltf.scene);
          this.releaseLoadersIfIdle();
          return;
        }
        const grp = gltf.scene;
        this.genieTexture = createSolidGenieTexture(
          this.gpuTier,
          this.isLowRam,
          this.isMobile,
          this.renderer.capabilities.getMaxAnisotropy()
        );

        grp.traverse((obj) => {
          if (obj instanceof Mesh) {
            if (obj.geometry) obj.geometry.morphAttributes = {};
            delete obj.morphTargetDictionary;
            delete obj.morphTargetInfluences;
            // Dispose original GLB material before swapping to custom GPU Genie material
            if (Array.isArray(obj.material)) {
              for (let i = 0; i < obj.material.length; i++) {
                disposeMaterialAndTextures(obj.material[i]);
              }
            } else if (obj.material) {
              disposeMaterialAndTextures(obj.material);
            }

            const mat = new MeshStandardMaterial({
              map: this.genieTexture,
              color: 0xffffff,
              metalness: 0.04,
              roughness: 0.34,
              envMapIntensity: 0.65,
              side: FrontSide,
            });
            attachSmoothGpuGenieShader(mat, this.genieProgressUniform);
            obj.material = mat;
            // Genie mesh deforms in vertex shader without customDepthMaterial -> disable static shadow
            obj.castShadow = false;
            obj.receiveShadow = false;
            obj.frustumCulled = false;
            this.genieMesh = obj;
          }
        });

        grp.position.set(0.15, 0.60, 0.15);
        grp.visible = false;
        this.genieGroup = grp;
        this.worldRoot.add(grp);
        this.telemetry.modelsLoaded.push('genie-window.glb');
        this.releaseLoadersIfIdle();
        this.precompileGroupAsync(grp);
        this.wake();
      },
      undefined,
      () => {
        this.activeGlbLoads = Math.max(0, this.activeGlbLoads - 1);
        this.releaseLoadersIfIdle();
      }
    );
  }

  private ensureIconLoaded(): void {
    if (this.iconRequested || this.disposed) return;
    this.iconRequested = true;

    const loader = this.ensureLoaders();
    this.activeGlbLoads += 1;
    loader.load(
      assetUrl('models/dockflow-icon.glb'),
      (gltf) => {
        this.activeGlbLoads = Math.max(0, this.activeGlbLoads - 1);
        if (this.disposed) {
          disposeObject3D(gltf.scene);
          this.releaseLoadersIfIdle();
          return;
        }
        const grp = gltf.scene;
        this.tuneSolidMaterials(grp);
        grp.visible = false;
        grp.position.set(0.12, 0.02, 0.15);
        this.iconGroup = grp;
        this.worldRoot.add(grp);
        this.applyThemeLook(stageBridge.state.theme, true);
        this.telemetry.modelsLoaded.push('dockflow-icon.glb');
        this.releaseLoadersIfIdle();
        this.precompileGroupAsync(grp);
        this.wake();
      },
      undefined,
      () => {
        this.activeGlbLoads = Math.max(0, this.activeGlbLoads - 1);
        this.releaseLoadersIfIdle();
      }
    );
  }

  /** Pre-compiles newly loaded GLB shaders asynchronously to eliminate mid-scroll compile hitches on ANGLE/Mesa. */
  private precompileGroupAsync(grp: Group): void {
    if (this.disposed || this.contextLost) return;
    const prevVis = grp.visible;
    grp.visible = true;
    const maybeAsync = (
      this.renderer as WebGLRenderer & {
        compileAsync?: (s: Scene, c: PerspectiveCamera) => Promise<Object3D>;
      }
    ).compileAsync;
    if (typeof maybeAsync === 'function') {
      maybeAsync
        .call(this.renderer, this.scene, this.camera)
        .catch(() => {})
        .finally(() => {
          if (!this.disposed && !prevVis && this.cur.section < 0.35 && grp === this.genieGroup) {
            grp.visible = false;
          }
          if (!this.disposed && !prevVis && this.cur.section < 4.2 && grp === this.iconGroup) {
            grp.visible = false;
          }
          this.wake();
        });
    } else {
      grp.visible = prevVis;
    }
  }

  /**
   * Enables FrontSide backface culling, downgrades unused MeshPhysicalMaterial -> MeshStandardMaterial
   * (cuts fragment shader cost & IBL fetches on AMD/Intel/Mesa/Mali/Adreno), and limits shadow casters.
   */
  private tuneSolidMaterials(root: Object3D): void {
    const maxAniso = Math.min(
      this.gpuTier === 'high' ? 8 : this.gpuTier === 'balanced' ? 4 : 2,
      this.renderer.capabilities.getMaxAnisotropy()
    );
    const allowShadows = this.gpuTier !== 'low' && !this.isLowRam;
    const boxSize = new Vector3();

    root.traverse((obj) => {
      if (!(obj instanceof Mesh)) return;

      let isMajorSilhouette = true;
      if (obj.geometry) {
        if (!obj.geometry.boundingBox) obj.geometry.computeBoundingBox();
        if (obj.geometry.boundingBox) {
          obj.geometry.boundingBox.getSize(boxSize);
          isMajorSilhouette = Math.max(boxSize.x, boxSize.y, boxSize.z) >= 0.42;
        }
      }
      obj.castShadow = isMajorSilhouette && allowShadows;
      obj.receiveShadow = isMajorSilhouette && allowShadows;

      const processMat = (m: Material): Material => {
        if (m instanceof MeshPhysicalMaterial) {
          const dropClearcoat = m.clearcoat === 0 || this.gpuTier !== 'high';
          if (dropClearcoat) {
            const std = new MeshStandardMaterial({
              color: m.color.clone(),
              roughness: m.roughness,
              metalness: m.metalness,
              emissive: m.emissive.clone(),
              emissiveIntensity: m.emissiveIntensity,
              map: m.map,
              envMapIntensity: m.envMapIntensity,
              side: FrontSide,
            });
            std.userData.origColor = std.color.clone();
            std.userData.origRoughness = std.roughness;
            std.userData.origMetalness = std.metalness;
            m.dispose();
            return std;
          }
        }
        if (m instanceof MeshStandardMaterial) {
          m.side = FrontSide;
          m.transparent = false;
          m.opacity = 1.0;
          m.depthWrite = true;
          if (m.map) {
            m.map.anisotropy = maxAniso;
            m.map.minFilter = LinearMipmapLinearFilter;
            m.map.magFilter = LinearFilter;
            m.map.needsUpdate = true;
          }
          if (!m.userData.origColor) {
            m.userData.origColor = m.color.clone();
            m.userData.origRoughness = m.roughness;
            m.userData.origMetalness = m.metalness;
          }
        }
        return m;
      };

      if (Array.isArray(obj.material)) {
        obj.material = obj.material.map(processMat);
      } else if (obj.material) {
        obj.material = processMat(obj.material);
      }
    });
  }

  private applyThemeLook(theme: ResolvedTheme, force = false): void {
    if (!force && this.appliedTheme === theme) return;
    this.appliedTheme = theme;
    const isDark = theme === 'dark';

    this.ensureThemeEnvLoaded(theme);
    if (isDark && this.envDarkRT) {
      this.scene.environment = this.envDarkRT.texture;
    } else if (!isDark && this.envLightRT) {
      this.scene.environment = this.envLightRT.texture;
    }

    this.renderer.toneMappingExposure = isDark ? 0.92 : 0.98;
    this.hemiLight.intensity = isDark ? 0.28 : 0.72;
    this.hemiLight.groundColor.setHex(isDark ? 0x09090b : 0xa8a8b2);
    this.keyLight.intensity = isDark ? 1.72 : 1.98;
    this.leftFillLight.intensity = isDark ? 0.46 : 0.74;
    this.rimLight.intensity = isDark ? 1.05 : 1.02;
    this.shadowFloorMat.opacity = isDark ? 0.45 : 0.15;
    if (this.bakedShadowMat) {
      this.bakedShadowMat.opacity = isDark ? 0.62 : 0.34;
    }

    const adjustGroup = (grp: Object3D | null) => {
      if (!grp) return;
      grp.traverse((obj) => {
        if (!(obj instanceof Mesh)) return;
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        for (let i = 0; i < mats.length; i++) {
          const m = mats[i];
          if (!(m instanceof MeshStandardMaterial) || !m.userData.origColor) continue;
          const orig = m.userData.origColor as Color;
          const lum = 0.299 * orig.r + 0.587 * orig.g + 0.114 * orig.b;
          const maxC = Math.max(orig.r, orig.g, orig.b);
          const minC = Math.min(orig.r, orig.g, orig.b);
          const isChromatic = maxC - minC > 0.12;

          if (isDark && !isChromatic) {
            if (lum < 0.25) {
              m.color.setRGB(0.038, 0.04, 0.046);
              m.roughness = 0.32;
              m.metalness = 0.38;
              m.envMapIntensity = 0.95;
            } else if (lum < 0.78) {
              m.color.setRGB(0.16, 0.165, 0.18);
              m.roughness = 0.34;
              m.metalness = 0.68;
              m.envMapIntensity = 1.0;
            } else {
              m.color.setRGB(0.76, 0.76, 0.79);
              m.roughness = 0.36;
              m.metalness = 0.04;
              m.envMapIntensity = 0.68;
            }
          } else {
            m.color.copy(orig);
            m.roughness = Math.max(0.28, m.userData.origRoughness as number);
            m.metalness = m.userData.origMetalness as number;
            m.envMapIntensity = 0.66;
          }
        }
      });
    };

    adjustGroup(this.stageGroup);
    adjustGroup(this.iconGroup);
    this.dockDotVisualState.fill(-1);
    if (this.renderer.shadowMap.enabled) {
      this.renderer.shadowMap.needsUpdate = true;
    }
  }

  private bindEvents(): void {
    this.unsubscribeBridge = stageBridge.subscribe(() => {
      const st = stageBridge.state;
      if (st.theme !== this.appliedTheme) {
        this.applyThemeLook(st.theme);
      }
      this.maybeTriggerLazyModels(st.scrollSection);

      const hiddenBoth =
        this.isStageHidden(this.cur.section) && this.isStageHidden(st.scrollSection);

      if (st.hapticPulseCount !== this.lastPulseSeen) {
        this.lastPulseSeen = st.hapticPulseCount;
        if (!hiddenBoth) {
          this.cur.hapticPulse = 1.0;
          for (let i = 0; i < this.iconBounce.length; i++) {
            this.iconBounce[i] = Math.max(this.iconBounce[i], 0.42 + (i % 2) * 0.18);
          }
        }
      }
      if (st.bounceSeq !== this.lastBounceSeq) {
        this.lastBounceSeq = st.bounceSeq;
        if (!hiddenBoth) {
          const idx = st.bounceIconIndex;
          if (idx >= 0 && idx < this.iconBounce.length) {
            this.iconBounce[idx] = 1.0;
          }
        }
      }
      if (!hiddenBoth) {
        this.scrollActiveUntil = performance.now() + 240;
        this.wake();
      } else {
        this.cur.section = st.scrollSection;
      }
    });

    this.canvas.addEventListener('webglcontextlost', this.handleContextLost, false);
    this.canvas.addEventListener('webglcontextrestored', this.handleContextRestored, false);
    window.addEventListener('resize', this.handleResize, { passive: true });
    window.addEventListener('pointermove', this.handlePointerMove, { passive: true });
    window.addEventListener('pointerdown', this.handlePointerDown, { passive: true });
    window.addEventListener('pointerup', this.handlePointerUp, { passive: true });
    window.addEventListener('pointercancel', this.handlePointerUp, { passive: true });
    window.addEventListener('blur', this.handlePointerUp);
    window.addEventListener('click', this.handleStageClick);
    document.addEventListener('visibilitychange', this.handleVisibility);

    document.fonts?.ready.then(() => {
      if (!this.disposed) {
        this.slotCacheValid = false;
        this.refreshSlotCache();
        if (!this.isStageHidden(this.cur.section)) this.wake();
      }
    });

    if (typeof ResizeObserver !== 'undefined' && document.body) {
      this.resizeObserver = new ResizeObserver(() => {
        if (this.disposed || this.roRafId) return;
        this.roRafId = requestAnimationFrame(() => {
          this.roRafId = 0;
          if (this.disposed) return;
          this.slotCacheValid = false;
          this.refreshSlotCache();
          if (!this.isStageHidden(this.cur.section)) this.wake();
        });
      });
      this.resizeObserver.observe(document.body);
    }
  }

  private handleContextLost = (e: Event): void => {
    e.preventDefault();
    this.contextLost = true;
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    this.telemetry.isRunning = false;
    this.callbacks.onContextLost?.();
  };

  private handleContextRestored = (): void => {
    if (this.disposed) return;
    this.contextLost = false;
    this.envLightRT?.dispose();
    this.envLightRT = null;
    this.envDarkRT?.dispose();
    this.envDarkRT = null;
    this.envLoadingLight = false;
    this.envLoadingDark = false;
    this.ensureThemeEnvLoaded(stageBridge.state.theme);
    if (this.genieTexture) this.genieTexture.needsUpdate = true;
    if (this.bakedShadowTex) this.bakedShadowTex.needsUpdate = true;
    if (this.renderer.shadowMap.enabled) this.renderer.shadowMap.needsUpdate = true;
    this.callbacks.onContextRestored?.();
    this.wake();
  };

  /** O(1) coalesced pointer listener (handles 1000-4000Hz gaming mice with zero allocations or raycasts). */
  private handlePointerMove = (e: PointerEvent): void => {
    const isTouch = e.pointerType === 'touch';
    const nx = (e.clientX / this.viewW) * 2 - 1;
    const ny = (e.clientY / this.viewH) * 2 - 1;

    if (this.pendingMonolithPress || this.draggingMonolith) {
      const dxPx = e.clientX - this.dragStartX;
      const dyPx = e.clientY - this.dragStartY;
      const dist = Math.hypot(dxPx, dyPx);
      if (this.pendingMonolithPress) {
        if (this.dragPointerIsTouch && dist > 6 && Math.abs(dyPx) > Math.abs(dxPx)) {
          // Vertical scroll intent on touch -> abort drag cleanly
          this.pendingMonolithPress = false;
          return;
        }
        if (dist > (this.dragPointerIsTouch ? 8 : 4)) {
          this.pendingMonolithPress = false;
          this.draggingMonolith = true;
          this.pointerMovedDuringDrag = true;
          this.setBodyCursor('grabbing');
          stageBridge.update({ monolithDragging: true }, 'monolithDragging');
        }
      }
      if (this.draggingMonolith) {
        const dx = dxPx / Math.max(200, this.viewW * 0.32);
        const dy = dyPx / Math.max(200, this.viewH * 0.32);
        stageBridge.state.monolithDragY = clamp(this.dragBaseY + dx * 1.25, -1.1, 1.1);
        stageBridge.state.monolithDragX = clamp(this.dragBaseX + dy * 0.72, -0.62, 0.62);
        this.pendingPtrX = nx;
        this.pendingPtrY = ny;
        this.wake();
        return;
      }
    }

    if (this.pointerDownOnStage) {
      const dxPx = e.clientX - this.dragStartX;
      const dyPx = e.clientY - this.dragStartY;
      const dist = Math.hypot(dxPx, dyPx);
      if (!this.draggingStage) {
        if (this.dragPointerIsTouch && dist > 6 && Math.abs(dyPx) > Math.abs(dxPx)) {
          this.pointerDownOnStage = false;
          return;
        }
        if (dist > (this.dragPointerIsTouch ? 8 : 5)) {
          this.draggingStage = true;
          this.pointerMovedDuringDrag = true;
          this.setBodyCursor('grabbing');
        }
      }
      if (this.draggingStage) {
        const dx = dxPx / Math.max(220, this.viewW * 0.36);
        const dy = dyPx / Math.max(220, this.viewH * 0.36);
        this.targetStageDragY = clamp(this.dragBaseY + dx * 0.78, -0.52, 0.52);
        this.targetStageDragX = clamp(this.dragBaseX + dy * 0.38, -0.26, 0.26);
        this.wake();
        return;
      }
    }

    if (isTouch) return;
    if (this.isStageHidden(this.cur.section)) return;

    this.pendingClientX = e.clientX;
    this.pendingClientY = e.clientY;
    this.pendingPtrX = nx;
    this.pendingPtrY = ny;
    this.pendingPtrTarget = e.target;
    this.pendingPtrTouch = false;
    this.pointerDirty = true;
    this.wake();
  };

  /** Runs at most once per RAF frame (throttled <= 60Hz) against 6 lightweight BoxGeometry proxies. */
  private processPointerHover(now: number): void {
    if (!this.pointerDirty || this.pendingPtrTouch) return;
    if (now - this.lastRaycastAt < 16) return;
    this.pointerDirty = false;
    this.lastRaycastAt = now;

    const inSlot = this.isPointInActiveSlot(this.pendingClientX, this.pendingClientY, 12);
    const interactiveDom = isInteractiveDOMTarget(this.pendingPtrTarget);

    if (this.cur.section < 2.65 && this.iconHitProxies.length > 0 && inSlot && !interactiveDom) {
      this.pointerNDC.set(this.pendingPtrX, -this.pendingPtrY);
      this.raycaster.setFromCamera(this.pointerNDC, this.camera);
      this.raycastHits.length = 0;
      this.raycaster.intersectObjects(this.iconHitProxies, false, this.raycastHits);
      const hitIdx =
        this.raycastHits.length > 0
          ? (this.raycastHits[0].object.userData.dockIndex as number)
          : -1;

      if (hitIdx !== this.hoveredIconIdx) {
        this.hoveredIconIdx = hitIdx;
        this.setBodyCursor(hitIdx >= 0 ? 'pointer' : 'grab');
        this.emitDockTooltip(hitIdx);
        if (hitIdx === 2) this.ensureGenieLoaded();
      } else if (hitIdx >= 0) {
        this.emitDockTooltip(hitIdx);
      } else {
        this.setBodyCursor('grab');
      }
    } else {
      if (this.hoveredIconIdx !== -1) {
        this.hoveredIconIdx = -1;
        this.emitDockTooltip(-1);
      }
      this.setBodyCursor(inSlot && !interactiveDom ? 'grab' : '');
    }
  }

  private handlePointerDown = (e: PointerEvent): void => {
    if (isInteractiveDOMTarget(e.target)) return;
    if (this.isStageHidden(this.cur.section)) return;
    this.pointerMovedDuringDrag = false;
    this.dragPointerIsTouch = e.pointerType === 'touch';

    if (!this.isPointInActiveSlot(e.clientX, e.clientY, 24)) return;

    if (this.cur.section > 4.2) {
      this.pendingMonolithPress = true;
      this.dragStartX = e.clientX;
      this.dragStartY = e.clientY;
      this.dragBaseY = stageBridge.state.monolithDragY;
      this.dragBaseX = stageBridge.state.monolithDragX;
    } else if (this.cur.section < 2.8) {
      this.pointerDownOnStage = true;
      this.dragStartX = e.clientX;
      this.dragStartY = e.clientY;
      this.dragBaseY = this.cur.stageDragY;
      this.dragBaseX = this.cur.stageDragX;
    }
  };

  private handlePointerUp = (): void => {
    this.pendingMonolithPress = false;
    if (this.draggingMonolith) {
      this.draggingMonolith = false;
      this.setBodyCursor('');
      stageBridge.update(
        { monolithDragging: false, monolithDragX: 0, monolithDragY: 0 },
        'monolithDragging'
      );
    }
    if (this.pointerDownOnStage || this.draggingStage) {
      this.pointerDownOnStage = false;
      this.draggingStage = false;
      this.targetStageDragX = 0;
      this.targetStageDragY = 0;
      this.setBodyCursor('');
      this.wake();
    }
  };

  private handleStageClick = (e: MouseEvent): void => {
    if (this.pointerMovedDuringDrag) {
      this.pointerMovedDuringDrag = false;
      return;
    }
    if (isInteractiveDOMTarget(e.target)) return;
    if (this.cur.section >= 2.65 || this.iconHitProxies.length === 0) return;

    let idx = this.hoveredIconIdx;
    if (idx < 0) {
      this.pointerNDC.set((e.clientX / this.viewW) * 2 - 1, -((e.clientY / this.viewH) * 2 - 1));
      this.raycaster.setFromCamera(this.pointerNDC, this.camera);
      this.raycastHits.length = 0;
      this.raycaster.intersectObjects(this.iconHitProxies, false, this.raycastHits);
      idx =
        this.raycastHits.length > 0
          ? (this.raycastHits[0].object.userData.dockIndex as number)
          : -1;
    }
    if (idx < 0) return;

    this.iconBounce[idx] = 1.0;

    if (this.cur.section > 1.45) {
      if (idx <= 3) {
        const toggle =
          stageBridge.state.smartCloseScenario === 'standard'
            ? !stageBridge.state.smartCloseClosed
            : true;
        stageBridge.update(
          { smartCloseScenario: 'standard', smartCloseClosed: toggle },
          'smartClose'
        );
      } else {
        const toggle =
          stageBridge.state.smartCloseScenario === 'excluded'
            ? !stageBridge.state.smartCloseClosed
            : true;
        stageBridge.update(
          { smartCloseScenario: 'excluded', smartCloseClosed: toggle },
          'smartClose'
        );
      }
      stageBridge.triggerHapticPulse();
      return;
    }

    if (idx === 2) {
      this.ensureGenieLoaded();
      const curGenie =
        stageBridge.state.genieManualTarget !== null
          ? stageBridge.state.genieManualTarget
          : stageBridge.state.genieScrollProgress;
      stageBridge.update({ genieManualTarget: curGenie > 0.5 ? 0 : 1 }, 'genie');
      stageBridge.triggerHapticPulse();
    } else {
      const nextFocus = stageBridge.state.focusedIconIndex === idx ? -1 : idx;
      stageBridge.update({ focusedIconIndex: nextFocus, genieManualTarget: null }, 'genie');
      stageBridge.triggerHapticPulse();
    }
  };

  private emitDockTooltip(idx: number): void {
    if (idx < 0 || idx >= this.dockIcons.length) {
      if (this.lastTipIdx !== -1) {
        this.lastTipIdx = -1;
        this.lastTipX = -9999;
        this.lastTipY = -9999;
        stageBridge.state.hoveredDock = null;
        stageBridge.notifyUIKey('hoveredDock');
      }
      return;
    }
    const icon = this.dockIcons[idx];
    icon.getWorldPosition(this.tempVec3);
    this.tempVec3.y += 0.54;
    this.tempVec3.project(this.camera);

    const rx = Math.round((this.tempVec3.x * 0.5 + 0.5) * this.viewW);
    const ry = Math.round((-this.tempVec3.y * 0.5 + 0.5) * this.viewH);
    if (idx === this.lastTipIdx && rx === this.lastTipX && ry === this.lastTipY) {
      return;
    }
    this.lastTipIdx = idx;
    this.lastTipX = rx;
    this.lastTipY = ry;

    const meta = DOCK_ICON_META[idx];
    const tip: DockHoverTooltip = {
      index: idx,
      name: meta.label,
      hint: meta.hint,
      screenX: rx,
      screenY: ry,
    };
    stageBridge.state.hoveredDock = tip;
    stageBridge.notifyUIKey('hoveredDock');
  }

  private handleResize = (): void => {
    if (this.disposed || this.resizeRafId) return;
    this.resizeRafId = requestAnimationFrame(() => {
      this.resizeRafId = 0;
      if (this.disposed) return;

      const w = Math.max(1, window.innerWidth);
      const h = Math.max(1, window.innerHeight);

      // Avoid reallocating WebGL MSAA backbuffer when iOS/Android address bar collapses mid-scroll
      const isMinorMobileUrlBarResize =
        this.isMobile && w === this.viewW && Math.abs(h - this.viewH) < 120;

      this.viewW = w;
      this.viewH = h;
      this.slotCacheValid = false;
      this.refreshSlotCache();

      if (!isMinorMobileUrlBarResize) {
        const dpr = this.computeTargetDpr();
        this.telemetry.dpr = dpr;
        this.renderer.setPixelRatio(dpr);
        this.renderer.setSize(w, h, false);
        // Re-detect Hz when moving window between 60Hz and 120/144/240Hz monitors
        this.hzDeltas.length = 0;
      }

      const aspect = w / h;
      this.camera.aspect = aspect;
      this.camera.fov = this.computeAdaptiveFov(aspect);
      this.lastAppliedViewW = 0;
      this.camera.clearViewOffset();
      this.camera.updateProjectionMatrix();
      if (!this.isStageHidden(this.cur.section)) this.wake();
    });
  };

  private handleVisibility = (): void => {
    this.isVisible = document.visibilityState === 'visible';
    if (!this.isVisible && this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
      this.telemetry.isRunning = false;
      this.consecutiveFrames = 0;
      this.syncCanvasAttributes(true);
    } else if (this.isVisible) {
      this.hzDeltas.length = 0;
      if (!this.isStageHidden(this.cur.section)) this.wake();
    }
  };

  public wake(): void {
    if (this.disposed || !this.isVisible || this.contextLost) return;
    if (this.rafId === null) {
      this.lastTickTime = 0;
      this.consecutiveFrames = 0;
      this.telemetry.isRunning = true;
      this.rafId = requestAnimationFrame(this.tick);
    }
  }

  private syncCanvasAttributes(force = false): void {
    if (!import.meta.env.DEV) return;
    const now = performance.now();
    if (!force && now - this.lastAttrSync < 400) return;
    this.lastAttrSync = now;
    const ds = this.canvas.dataset;
    ds.rafActive = String(this.telemetry.isRunning);
    ds.fps = String(this.measuredFps);
    ds.frameMs = String(this.telemetry.lastFrameMs);
    if (force) {
      ds.drawCalls = String(this.telemetry.drawCalls);
      ds.triangles = String(this.telemetry.triangles);
      ds.hz = String(this.detectedHz);
      ds.dpr = String(this.telemetry.dpr);
      ds.gpuTier = this.gpuTier;
      ds.gpuRenderer = this.gpuRendererName.slice(0, 64);
      ds.models = this.telemetry.modelsLoaded.join(',');
    }
  }

  private trackValue(curVal: number, targetVal: number, factor: number, weight = 1): number {
    const next = lerp(curVal, targetVal, factor);
    const err = Math.abs(targetVal - next) * weight;
    if (err > this.frameMaxDelta) this.frameMaxDelta = err;
    return next;
  }

  /** Mutates pre-allocated `this.targetPose` (zero per-frame object allocations). */
  private computeTargetPose(sec: number): TargetPose {
    const w = this.viewW;
    const h = this.viewH;
    const halfTanV = Math.tan((this.camera.fov * Math.PI) / 360);
    const stacked = this.isStackedLayout(w, h);
    if (!this.slotCacheValid) this.refreshSlotCache();

    const clamped = clamp(sec, 0, 5);
    const heroToMid = smoothstep(0.18, 0.88, clamped);
    const midToDownload = smoothstep(3.65, 4.78, clamped);

    const subjectW = lerp(lerp(6.55, 5.75, heroToMid), 2.55, midToDownload);
    const subjectH = lerp(lerp(3.85, 3.55, heroToMid), 2.55, midToDownload);
    const lookX = lerp(lerp(0.10, 0.0, heroToMid), 0.12, midToDownload);
    const lookY = lerp(lerp(0.16, -0.06, heroToMid), 0.02, midToDownload);
    const lookZ = lerp(0.0, 0.15, midToDownload);
    const camY = lookY + lerp(0.56, 0.18, midToDownload);

    const p = this.targetPose;
    p.camX = lookX;
    p.camY = camY;
    p.lookX = lookX;
    p.lookY = lookY;
    p.lookZ = lookZ;
    p.stacked = stacked;
    p.activeSlotSec = clamped < 0.55 ? 0 : clamped < 1.55 ? 1 : clamped < 3.4 ? 2 : 5;

    if (stacked) {
      const isPhone = w <= 768;
      const topPad = isPhone ? 62 : 76;
      const bandH = isPhone ? clamp(h * 0.34, 224, 305) : clamp(h * 0.34, 260, 360);
      const pillReserve = lerp(6, 48, heroToMid);
      const availW = Math.max(200, w - (isPhone ? 16 : 48));
      const availH = Math.max(165, bandH - pillReserve);

      const mobileZoom = isPhone ? 0.86 : 0.92;
      const zForW = (subjectW * h) / (2 * halfTanV * Math.max(160, availW * 0.95));
      const zForH = (subjectH * h) / (2 * halfTanV * Math.max(145, availH * 0.92));
      p.camZ = clamp(Math.max(zForW, zForH) * mobileZoom, 5.4, 24.0);
      p.viewOffsetX = 0;
      p.viewOffsetY = h * 0.5 - (topPad + availH * 0.5);
      return p;
    }

    const s0 = this.slotLayoutCache[0];
    const s1 = this.slotLayoutCache[1];
    const s5 = this.slotLayoutCache[5];
    const w0 = s0 ? s0.width : w * 0.48;
    const w1 = s1 ? s1.width : w0;
    const w5 = s5 ? s5.width : w0;
    const cx0 = s0 ? s0.left + s0.width * 0.5 : w * 0.72;
    const cx1 = s1 ? s1.left + s1.width * 0.5 : cx0;
    const cx5 = s5 ? s5.left + s5.width * 0.5 : cx0;

    const slotW = Math.max(240, lerp(lerp(w0, w1, heroToMid), w5, midToDownload));
    const slotCenterX = lerp(lerp(cx0, cx1, heroToMid), cx5, midToDownload);
    const topPad = h <= 540 ? 52 : 84;
    const baseBot = h <= 540 ? 14 : 28;
    const pillBot = h <= 540 ? 50 : 74;
    const bottomPad = lerp(baseBot, pillBot, heroToMid);
    const slotH = Math.max(200, h - topPad - bottomPad);
    const slotCenterY = topPad + slotH * 0.5;

    const zForW = (subjectW * h) / (2 * halfTanV * Math.max(160, slotW * 0.88));
    const zForH = (subjectH * h) / (2 * halfTanV * Math.max(135, slotH * 0.82));
    p.camZ = clamp(Math.max(zForW, zForH), 5.8, 26.0);
    p.viewOffsetX = w * 0.5 - slotCenterX;
    p.viewOffsetY = h * 0.5 - slotCenterY;
    return p;
  }

  private tick = (now: number): void => {
    this.rafId = null;
    if (this.disposed || !this.isVisible || this.contextLost) {
      this.telemetry.isRunning = false;
      return;
    }

    const isWakeFrame = this.lastTickTime === 0;
    const rawDtMs = isWakeFrame ? 1000 / this.detectedHz : now - this.lastTickTime;
    this.lastTickTime = now;
    this.consecutiveFrames += 1;

    // Detect monitor refresh rate (30Hz battery-saver, 60, 120, 144, 165, 240+ Hz) from consecutive frames
    if (!isWakeFrame && this.hzDeltas.length < 16 && rawDtMs > 1.5 && rawDtMs < 42.0) {
      this.hzDeltas.push(rawDtMs);
      if (this.hzDeltas.length === 16) {
        const sorted = this.hzDeltas.slice().sort((a, b) => a - b);
        const medianMs = sorted[8];
        const estHz = Math.round(1000 / medianMs);
        this.detectedHz =
          estHz >= 210
            ? 240
            : estHz >= 155
              ? 165
              : estHz >= 132
                ? 144
                : estHz >= 105
                  ? 120
                  : estHz <= 38
                    ? 30
                    : 60;
        const nextDpr = this.computeTargetDpr();
        if (Math.abs(nextDpr - this.telemetry.dpr) > 0.01) {
          this.telemetry.dpr = nextDpr;
          this.renderer.setPixelRatio(nextDpr);
          this.renderer.setSize(this.viewW, this.viewH, false);
        }
        this.syncCanvasAttributes(true);
      }
    }

    const dt = Math.min(0.05, Math.max(0.0005, rawDtMs / 1000));
    const damp = this.reducedMotion ? 1.0 : 1 - Math.exp(-5.4 * dt);
    const fastDamp = this.reducedMotion ? 1.0 : 1 - Math.exp(-7.2 * dt);
    const ptrDamp = this.reducedMotion ? 1.0 : 1 - Math.exp(-4.2 * dt);

    if (this.introActive) {
      if (this.introStartTime === 0) this.introStartTime = now;
      this.introProgress = Math.min(1, (now - this.introStartTime) / 1350);
      if (this.introProgress >= 1) this.introActive = false;
    }
    const introEase = 1 - Math.pow(1 - this.introProgress, 3);

    const st = stageBridge.state;
    const isDark = st.theme === 'dark';

    const targetGenie =
      st.genieManualTarget !== null ? st.genieManualTarget : st.genieScrollProgress;
    const targetClosed = st.smartCloseClosed ? 1 : 0;
    const targetExcluded = st.smartCloseScenario === 'excluded' ? 1 : 0;
    const targetPtrX = this.reducedMotion ? 0 : this.pendingPtrX;
    const targetPtrY = this.reducedMotion ? 0 : this.pendingPtrY;
    const focusTargetX = st.focusedIconIndex >= 0 ? (st.focusedIconIndex - 2.5) * 0.28 : 0;

    this.frameMaxDelta = 0;

    this.cur.section = this.trackValue(this.cur.section, st.scrollSection, damp);
    this.cur.pointerX = this.trackValue(this.cur.pointerX, targetPtrX, ptrDamp);
    this.cur.pointerY = this.trackValue(this.cur.pointerY, targetPtrY, ptrDamp);
    this.cur.genie = this.trackValue(this.cur.genie, targetGenie, fastDamp);
    this.cur.smartClosed = this.trackValue(this.cur.smartClosed, targetClosed, fastDamp);
    this.cur.smartIsExcluded = this.trackValue(this.cur.smartIsExcluded, targetExcluded, fastDamp);
    this.cur.focusShiftX = this.trackValue(this.cur.focusShiftX, focusTargetX, damp);
    this.cur.dragRotX = this.trackValue(this.cur.dragRotX, st.monolithDragX, fastDamp);
    this.cur.dragRotY = this.trackValue(this.cur.dragRotY, st.monolithDragY, fastDamp);
    this.cur.stageDragX = this.trackValue(this.cur.stageDragX, this.targetStageDragX, fastDamp);
    this.cur.stageDragY = this.trackValue(this.cur.stageDragY, this.targetStageDragY, fastDamp);

    if (this.cur.hapticPulse > 0.001) {
      this.cur.hapticPulse *= Math.exp(-3.8 * dt);
      if (this.cur.hapticPulse < 0.002) this.cur.hapticPulse = 0;
      if (this.cur.hapticPulse > this.frameMaxDelta) this.frameMaxDelta = this.cur.hapticPulse;
    }

    const s = this.cur.section;
    const heroManualGenie = st.genieManualTarget !== null && s < 0.65 ? 1 : 0;
    const genieBlend = Math.max(
      heroManualGenie,
      smoothstep(0.42, 0.78, s) * (1 - smoothstep(1.38, 1.76, s))
    );
    const smartBlend = smoothstep(1.52, 1.92, s) * (1 - smoothstep(2.40, 2.82, s));
    const stageExit = smoothstep(2.48, 2.95, s);
    const downloadBlend = smoothstep(4.32, 4.78, s);

    // Zero-GPU offscreen sleep while opaque #interface / #features cover the viewport
    const any3DVisible = stageExit < 0.99 || downloadBlend > 0.015;
    if (!any3DVisible) {
      if (!this.canvasHidden) {
        this.canvasHidden = true;
        this.canvas.style.visibility = 'hidden';
        if (this.shadowFloorMesh) this.shadowFloorMesh.visible = false;
        this.emitDockTooltip(-1);
        this.setBodyCursor('');
      }
      this.cur.section = st.scrollSection;
      this.cur.hapticPulse = 0;
      this.telemetry.isRunning = false;
      this.syncCanvasAttributes(true);
      return;
    }
    if (this.canvasHidden) {
      this.canvasHidden = false;
      this.canvas.style.visibility = '';
    }

    const pose = this.computeTargetPose(s);
    const introCamZ = (1 - introEase) * 1.05;
    const introCamY = (1 - introEase) * 0.20;
    const invW = 1 / this.viewW;

    this.cur.camX = this.trackValue(this.cur.camX, pose.camX + this.cur.pointerX * 0.16, damp);
    this.cur.camY = this.trackValue(
      this.cur.camY,
      pose.camY - this.cur.pointerY * 0.10 + introCamY,
      damp
    );
    this.cur.camZ = this.trackValue(this.cur.camZ, pose.camZ + introCamZ, damp);
    this.cur.lookX = this.trackValue(this.cur.lookX, pose.lookX, damp);
    this.cur.lookY = this.trackValue(this.cur.lookY, pose.lookY, damp);
    this.cur.lookZ = this.trackValue(this.cur.lookZ, pose.lookZ, damp);
    this.cur.viewOffsetX = this.trackValue(this.cur.viewOffsetX, pose.viewOffsetX, fastDamp, invW);
    this.cur.viewOffsetY = this.trackValue(this.cur.viewOffsetY, pose.viewOffsetY, fastDamp, invW);

    this.applyCameraViewOffset(this.viewW, this.viewH, this.cur.viewOffsetX, this.cur.viewOffsetY);
    this.camera.position.set(this.cur.camX, this.cur.camY, this.cur.camZ);
    this.camera.lookAt(this.cur.lookX, this.cur.lookY, this.cur.lookZ);

    this.processPointerHover(now);

    const newKeyX = 3.2 - (1 - introEase) * 2.8 + Math.sin(s * 0.8) * 1.2;
    this.keyLight.position.x = newKeyX;

    this.worldRoot.rotation.y = this.cur.pointerX * 0.042 + this.cur.stageDragY;
    this.worldRoot.rotation.x = this.cur.pointerY * 0.020 + this.cur.stageDragX;

    if (this.shadowFloorMesh) {
      this.shadowFloorMesh.visible = this.renderer.shadowMap.enabled && stageExit < 0.95;
    }

    let shadowSceneChanged =
      this.introActive ||
      this.draggingMonolith ||
      this.draggingStage ||
      Math.abs(newKeyX - this.lastShadowKeyX) > 0.015 ||
      Math.abs(this.cur.smartClosed - this.lastShadowClosed) > 0.004 ||
      Math.abs(this.cur.genie - this.lastShadowGenie) > 0.01;

    if (this.stageGroup) {
      this.stageGroup.visible = stageExit < 0.99;
      this.stageGroup.position.y = -stageExit * 5.2;
      if (this.bakedShadowPlane) {
        this.bakedShadowPlane.visible = stageExit < 0.95;
      }

      if (this.winPrimary) {
        const useGenieNow = genieBlend > 0.48 && this.genieGroup !== null;
        const closedDrop = smartBlend * this.cur.smartClosed;
        const winScale = Math.max(0.001, (1 - closedDrop * 0.92) * (0.94 + 0.06 * introEase));
        this.winPrimary.visible = !useGenieNow && closedDrop < 0.96 && stageExit < 0.95;

        const smartAppX = lerp(-0.62, 0.72, this.cur.smartIsExcluded);
        const targetWinX = lerp(
          0.15 + this.cur.focusShiftX * (1 - genieBlend),
          smartAppX,
          smartBlend
        );

        this.winPrimary.position.set(
          targetWinX,
          0.60 - (1 - introEase) * 0.22 - closedDrop * 0.65,
          0.15 - closedDrop * 0.55
        );
        this.winPrimary.rotation.y =
          lerp(
            -0.095 + this.cur.focusShiftX * 0.14,
            lerp(0.08, -0.10, this.cur.smartIsExcluded),
            smartBlend
          ) *
          (1 - smoothstep(0.0, 0.42, genieBlend));
        this.winPrimary.scale.setScalar(winScale);
      }

      const sideFactor =
        (1 - smoothstep(0.08, 0.52, genieBlend)) *
        (1 - smoothstep(0.08, 0.50, smartBlend)) *
        (1 - stageExit);
      if (this.winSecondary) {
        const boost = st.focusedIconIndex === 0 || st.focusedIconIndex === 1 ? 0.25 : 0;
        this.winSecondary.visible = sideFactor > 0.03;
        this.winSecondary.position.set(
          lerp(0.15, -1.46, sideFactor),
          lerp(0.60, 0.88 - (1 - introEase) * 0.18 + boost * 0.4, sideFactor),
          lerp(-0.25, -0.74 + boost * 1.1, sideFactor)
        );
        this.winSecondary.scale.setScalar(Math.max(0.01, sideFactor));
      }
      if (this.winTertiary) {
        const boost = st.focusedIconIndex === 4 || st.focusedIconIndex === 5 ? 0.25 : 0;
        this.winTertiary.visible = sideFactor > 0.03;
        this.winTertiary.position.set(
          lerp(0.15, 1.74, sideFactor),
          lerp(0.60, 0.38 - (1 - introEase) * 0.20 + boost * 0.4, sideFactor),
          lerp(-0.25, -1.04 + boost * 1.1, sideFactor)
        );
        this.winTertiary.scale.setScalar(Math.max(0.01, sideFactor));
      }

      if (this.dockRoot) {
        const hapticDip =
          Math.sin(this.cur.hapticPulse * Math.PI * 2) * this.cur.hapticPulse * 0.035;
        this.dockRoot.position.y = -1.30 - hapticDip;
      }

      for (let idx = 0; idx < this.dockIcons.length; idx++) {
        const icon = this.dockIcons[idx];
        const dist = this.hoveredIconIdx >= 0 ? Math.abs(idx - this.hoveredIconIdx) : 99;
        const targetScale = dist === 0 ? 1.16 : dist === 1 ? 1.06 : 1.0;
        const targetLift = dist === 0 ? 0.13 : dist === 1 ? 0.045 : 0.0;

        this.iconScales[idx] = this.trackValue(this.iconScales[idx], targetScale, fastDamp);
        this.iconLiftY[idx] = this.trackValue(this.iconLiftY[idx], targetLift, fastDamp);

        if (this.iconBounce[idx] > 0.002) {
          this.iconBounce[idx] *= Math.exp(-3.6 * dt);
          if (this.iconBounce[idx] < 0.003) this.iconBounce[idx] = 0;
          if (this.iconBounce[idx] > this.frameMaxDelta) this.frameMaxDelta = this.iconBounce[idx];
          shadowSceneChanged = true;
        }

        const bounceOffset = Math.sin(this.iconBounce[idx] * Math.PI) * 0.14;
        const captureDip =
          idx === 2
            ? Math.sin(clamp((this.cur.genie - 0.70) / 0.30, 0, 1) * Math.PI) * 0.08
            : 0;
        const baseY = (icon.userData.baseY as number) ?? 0.39;
        icon.position.y = baseY + this.iconLiftY[idx] + bounceOffset - captureDip;
        icon.scale.setScalar(this.iconScales[idx]);
      }

      // Single InstancedMesh update for all 6 Dock LED dots (dirty-checked per dot)
      if (this.dockDotInstanced) {
        let matrixDirty = false;
        let colorDirty = false;
        for (let idx = 0; idx < this.dockDotBasePos.length; idx++) {
          let active = true;
          let highlight = false;
          if (smartBlend > 0.15) {
            if (idx === 1) {
              const safariOff =
                this.cur.smartClosed * (1 - this.cur.smartIsExcluded) * smartBlend;
              active = safariOff < 0.5;
              highlight = active && this.cur.smartIsExcluded < 0.5;
            } else if (idx === 4) {
              highlight = this.cur.smartIsExcluded > 0.4;
            }
          } else if (idx === this.hoveredIconIdx || (genieBlend > 0.2 && idx === 2)) {
            highlight = true;
          }

          const stateCode = (!active ? 0 : highlight ? 2 : 1) + (isDark ? 10 : 0);
          if (stateCode !== this.dockDotVisualState[idx]) {
            this.dockDotVisualState[idx] = stateCode;
            const pos = this.dockDotBasePos[idx];
            const sc = !active ? 0.58 : highlight ? 1.32 : 1.0;
            this.tempScaleVec.setScalar(sc);
            this.tempMat4.compose(pos, this.dockDotInstanced.quaternion, this.tempScaleVec);
            this.dockDotInstanced.setMatrixAt(idx, this.tempMat4);
            matrixDirty = true;

            if (!active) {
              this.tempColor.setHex(isDark ? 0x27272a : 0xd4d4d8);
            } else if (highlight) {
              this.tempColor.setHex(0x22c55e);
            } else {
              this.tempColor.setHex(isDark ? 0xf4f4f5 : 0x18181b);
            }
            this.dockDotInstanced.setColorAt(idx, this.tempColor);
            colorDirty = true;
          }
        }
        if (matrixDirty) this.dockDotInstanced.instanceMatrix.needsUpdate = true;
        if (colorDirty && this.dockDotInstanced.instanceColor) {
          this.dockDotInstanced.instanceColor.needsUpdate = true;
        }
      }
    }

    if (this.genieGroup && this.genieMesh) {
      const showGenie = genieBlend > 0.48 && stageExit < 0.95 && this.cur.genie < 0.985;
      this.genieGroup.visible = showGenie;
      if (showGenie) {
        this.genieProgressUniform.value = clamp(this.cur.genie, 0, 1);
        this.genieGroup.position.set(0.15, 0.60, 0.15);
      }
    }

    if (this.iconGroup) {
      const showIcon = downloadBlend > 0.015;
      this.iconGroup.visible = showIcon;
      if (showIcon) {
        const easeIn = smoothstep(0, 1, downloadBlend);
        this.iconGroup.scale.setScalar(0.60 + 0.26 * easeIn);
        this.iconGroup.position.set(0.12, lerp(-1.25, 0.04, easeIn), 0.15);
        this.iconGroup.rotation.y = -0.34 + this.cur.pointerX * 0.20 + this.cur.dragRotY;
        this.iconGroup.rotation.x = 0.08 + this.cur.pointerY * 0.10 + this.cur.dragRotX;
      }
    }

    if (this.renderer.shadowMap.enabled && shadowSceneChanged) {
      const minShadowGap = this.gpuTier === 'high' ? 14 : 30;
      if (now - this.lastShadowUpdateAt >= minShadowGap) {
        this.renderer.shadowMap.needsUpdate = true;
        this.lastShadowUpdateAt = now;
        this.lastShadowKeyX = newKeyX;
        this.lastShadowGenie = this.cur.genie;
        this.lastShadowClosed = this.cur.smartClosed;
      }
    }

    const t0 = performance.now();
    this.renderer.render(this.scene, this.camera);
    const frameMs = performance.now() - t0;

    // Live Adaptive Performance Governor (immune to wake gaps & 30Hz OS battery saver; 3s cooldown)
    if (!isWakeFrame && this.consecutiveFrames >= 3 && rawDtMs > 1.5 && rawDtMs < 120) {
      this.emaIntervalMs = lerp(this.emaIntervalMs, rawDtMs, 0.14);
      this.emaRenderMs = lerp(this.emaRenderMs, frameMs, 0.18);
      const realGpuStall =
        this.emaRenderMs > 8.5 ||
        (this.emaIntervalMs > 28.0 && this.detectedHz > 40 && this.emaRenderMs > 3.5);
      if (realGpuStall && now - this.lastDowngradeAt > 3000) {
        this.slowFrameStreak += 1;
        if (this.slowFrameStreak >= 24) {
          this.slowFrameStreak = 0;
          this.lastDowngradeAt = now;
          if (this.gpuTier === 'high') {
            this.applyQualityTier('balanced', true, false);
          } else if (this.gpuTier === 'balanced') {
            this.applyQualityTier('low', true, true);
          }
        }
      } else {
        this.slowFrameStreak = Math.max(0, this.slowFrameStreak - 1);
      }
    }

    this.telemetry.framesRendered += 1;
    this.telemetry.lastFrameMs = Math.round(frameMs * 100) / 100;
    this.telemetry.drawCalls = this.renderer.info.render.calls;
    this.telemetry.triangles = this.renderer.info.render.triangles;

    this.fpsFrameCount += 1;
    if (this.fpsSampleStart === 0) {
      this.fpsSampleStart = now;
    } else if (now - this.fpsSampleStart >= 400) {
      this.measuredFps = Math.min(
        360,
        Math.round((this.fpsFrameCount * 1000) / (now - this.fpsSampleStart))
      );
      this.fpsFrameCount = 0;
      this.fpsSampleStart = now;
    }

    const stillMoving =
      this.introActive ||
      this.frameMaxDelta > 0.0004 ||
      this.draggingMonolith ||
      this.draggingStage ||
      this.pointerDirty ||
      now < this.scrollActiveUntil;
    if (stillMoving) {
      this.syncCanvasAttributes(false);
      this.rafId = requestAnimationFrame(this.tick);
    } else {
      this.telemetry.isRunning = false;
      this.fpsFrameCount = 0;
      this.fpsSampleStart = 0;
      this.syncCanvasAttributes(true);
    }
  };

  public dispose(): void {
    this.disposed = true;
    this.setBodyCursor('');
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    if (this.resizeRafId) cancelAnimationFrame(this.resizeRafId);
    if (this.roRafId) cancelAnimationFrame(this.roRafId);

    this.unsubscribeBridge?.();
    this.resizeObserver?.disconnect();
    this.resizeObserver = null;

    this.canvas.removeEventListener('webglcontextlost', this.handleContextLost);
    this.canvas.removeEventListener('webglcontextrestored', this.handleContextRestored);
    window.removeEventListener('resize', this.handleResize);
    window.removeEventListener('pointermove', this.handlePointerMove);
    window.removeEventListener('pointerdown', this.handlePointerDown);
    window.removeEventListener('pointerup', this.handlePointerUp);
    window.removeEventListener('pointercancel', this.handlePointerUp);
    window.removeEventListener('blur', this.handlePointerUp);
    window.removeEventListener('click', this.handleStageClick);
    document.removeEventListener('visibilitychange', this.handleVisibility);

    disposeObject3D(this.scene);
    this.genieTexture?.dispose();
    this.bakedShadowTex?.dispose();
    this.envLightRT?.dispose();
    this.envDarkRT?.dispose();
    this.keyLight?.shadow?.map?.dispose();
    this.dracoLoader?.dispose();
    this.renderer?.renderLists?.dispose();
    this.renderer?.dispose();
    if (import.meta.env.DEV) {
      delete window.__DOCKFLOW_STAGE__;
    }
  }
}
