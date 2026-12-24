import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { DRACOLoader } from 'three/examples/jsm/loaders/DRACOLoader.js';
import { stageBridge, type DockHoverTooltip, type ResolvedTheme } from './stageBridge';
import { assetUrl } from '../utils/assetUrl';

export interface StageCallbacks {
  onHeroReady?: () => void;
  onWebGLError?: () => void;
}

interface Telemetry {
  framesRendered: number;
  isRunning: boolean;
  lastFrameMs: number;
  dpr: number;
  drawCalls: number;
  triangles: number;
  modelsLoaded: string[];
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

function createSolidGenieTexture(maxAnisotropy = 16): THREE.CanvasTexture {
  // Crisp 2x Retina resolution (2048x1280) with glTF-compatible flipY=false so titlebar stays at TOP
  const w = 2048;
  const h = 1280;
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext('2d')!;
  ctx.scale(2, 2);

  const lw = 1024;
  const lh = 640;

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
  for (const [cx, color] of dots) {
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
  widths.forEach((barW, idx) => {
    ctx.fillStyle = idx === 0 ? '#b8b8be' : '#ccced3';
    ctx.beginPath();
    ctx.roundRect(312, 198 + idx * 44, barW, 14, 7);
    ctx.fill();
  });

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

  const tex = new THREE.CanvasTexture(canvas);
  tex.flipY = false;
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.generateMipmaps = true;
  tex.minFilter = THREE.LinearMipmapLinearFilter;
  tex.magFilter = THREE.LinearFilter;
  tex.anisotropy = Math.min(16, maxAnisotropy);
  tex.needsUpdate = true;
  return tex;
}

/**
 * Pure C2-continuous Quintic S-curve macOS Genie funnel deformation on GPU (72x48 mesh).
 * Zero piecewise branches, zero horizontal clamping kinks — completely fluid liquid curve
 * with vertical tangents at both top corners and the Dock icon entry slot!
 */
function attachSmoothGpuGenieShader(
  mat: THREE.MeshStandardMaterial,
  progressUniform: { value: number }
): void {
  const genieHelperGLSL = `
    uniform float uGenieProgress;

    float quinticSmooth(float x) {
      float t = clamp(x, 0.0, 1.0);
      return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
    }

    vec3 evalGeniePos(vec3 p, float prog) {
      // glTF local axes from Blender (+90 deg X): p.x = width, p.y = thickness, p.z = -height
      float W = 3.24;
      float H = 2.04;
      float targetX = -0.61;
      float targetUp = -1.78;

      float u = p.x / (W * 0.5);
      float up = -p.z;
      float v = clamp((up + H * 0.5) / H, 0.0, 1.0); // 0 = bottom, 1 = top

      // Completely smooth, branchless progression of bottom edge & top edge
      float tFunnel = quinticSmooth(prog / 0.44);
      float tBot = quinticSmooth(prog / 0.52);
      float tTop = quinticSmooth((prog - 0.14) / 0.86);

      float curBot = mix(-H * 0.5, targetUp, tBot);
      float curTop = mix(H * 0.5, targetUp + 0.05, tTop);
      float newUp = mix(curBot, curTop, v);

      // Normalized rail height h in [0..1] along the full funnel span
      float h = clamp((newUp - targetUp) / (H * 0.5 - targetUp), 0.0, 1.0);
      // Quintic S-curve: zero slope & zero curvature at BOTH ends -> silky bell funnel!
      float s = quinticSmooth(h);

      float neckW = 0.092;
      float widthFactor = mix(1.0, mix(neckW, 1.0, s), tFunnel);

      float cx = targetX * (1.0 - s) * tFunnel;
      float nx = cx + u * (W * 0.5) * widthFactor;

      float bow = sin(h * 3.14159265) * tFunnel * (1.0 - tTop * 0.7) * 0.15;
      float tScale = 0.28 + 0.72 * widthFactor;
      float ny = p.y * tScale - bow - tTop * 0.05;
      float nz = -newUp;
      return vec3(nx, ny, nz);
    }
  `;

  mat.onBeforeCompile = (shader) => {
    shader.uniforms.uGenieProgress = progressUniform;
    shader.vertexShader = genieHelperGLSL + shader.vertexShader;

    shader.vertexShader = shader.vertexShader.replace(
      '#include <beginnormal_vertex>',
      `
      vec3 objectNormal = vec3(normal);
      if (uGenieProgress > 0.0005) {
        float eps = 0.014;
        vec3 p0 = evalGeniePos(position, uGenieProgress);
        vec3 px = evalGeniePos(position + vec3(eps, 0.0, 0.0), uGenieProgress);
        vec3 py = evalGeniePos(position + vec3(0.0, eps, 0.0), uGenieProgress);
        vec3 pz = evalGeniePos(position + vec3(0.0, 0.0, eps), uGenieProgress);
        mat3 J = mat3(px - p0, py - p0, pz - p0) / eps;
        vec3 transformedN = normalize(transpose(inverse(J)) * normal);
        objectNormal = mix(objectNormal, transformedN, smoothstep(0.0, 0.08, uGenieProgress));
      }
      `
    );

    shader.vertexShader = shader.vertexShader.replace(
      '#include <begin_vertex>',
      `
      vec3 transformed = uGenieProgress > 0.0005
        ? evalGeniePos(position, uGenieProgress)
        : vec3(position);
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
  private renderer!: THREE.WebGLRenderer;
  private scene!: THREE.Scene;
  private camera!: THREE.PerspectiveCamera;
  private pmremGenerator!: THREE.PMREMGenerator;
  private envLightRT: THREE.WebGLRenderTarget | null = null;
  private envDarkRT: THREE.WebGLRenderTarget | null = null;
  private dracoLoader!: DRACOLoader;
  private gltfLoader!: GLTFLoader;

  private raycaster = new THREE.Raycaster();
  private pointerNDC = new THREE.Vector2(-10, -10);
  private iconHitMeshes: THREE.Object3D[] = [];
  private hoveredIconIdx = -1;
  private iconScales = [1, 1, 1, 1, 1, 1];
  private iconLiftY = [0, 0, 0, 0, 0, 0];
  private iconBounce = [0, 0, 0, 0, 0, 0];
  private tempVec3 = new THREE.Vector3();

  private worldRoot = new THREE.Group();
  private stageGroup: THREE.Group | null = null;
  private dockRoot: THREE.Object3D | null = null;
  private winPrimary: THREE.Object3D | null = null;
  private winSecondary: THREE.Object3D | null = null;
  private winTertiary: THREE.Object3D | null = null;
  private dockDots: THREE.Mesh[] = [];
  private dockIcons: THREE.Object3D[] = [];

  private genieGroup: THREE.Group | null = null;
  private genieMesh: THREE.Mesh | null = null;
  private genieTexture: THREE.CanvasTexture | null = null;
  private genieProgressUniform = { value: 0 };

  private iconGroup: THREE.Group | null = null;

  private hemiLight!: THREE.HemisphereLight;
  private keyLight!: THREE.DirectionalLight;
  private leftFillLight!: THREE.DirectionalLight;
  private rimLight!: THREE.DirectionalLight;
  private shadowFloorMat!: THREE.ShadowMaterial;
  private appliedTheme: ResolvedTheme | null = null;

  // Refresh-rate detection (60 / 120 / 144 / 165 / 240+ Hz) & adaptive multi-monitor budget
  private rafId: number | null = null;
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

  private targetStageDragX = 0;
  private targetStageDragY = 0;
  private draggingStage = false;
  private pointerDownOnStage = false;
  private pointerMovedDuringDrag = false;
  private slotElements: Partial<Record<0 | 1 | 2 | 5, HTMLElement | null>> = {};
  private slotLayoutCache: Partial<
    Record<0 | 1 | 2 | 5, { docTop: number; left: number; width: number; height: number }>
  > = {};
  private slotCacheValid = false;
  private lastStackedSlotSec: number = -1;
  private lastAppliedOffsetX = 99999;
  private lastAppliedOffsetY = 99999;
  private lastAppliedViewW = 0;
  private lastAppliedViewH = 0;
  private scrollActiveUntil = 0;

  private lastPulseSeen = 0;
  private lastBounceSeq = 0;
  private draggingMonolith = false;
  private dragStartX = 0;
  private dragStartY = 0;
  private dragBaseY = 0;
  private dragBaseX = 0;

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

    try {
      this.initRenderer();
    } catch {
      this.callbacks.onWebGLError?.();
      return;
    }

    this.initScene();
    this.bindEvents();
    this.loadAssets();

    window.__DOCKFLOW_STAGE__ = {
      getTelemetry: () => ({ ...this.telemetry }),
      setGenie: (v) => stageBridge.update({ genieManualTarget: v }, true),
    };
  }

  private computeTargetDpr(): number {
    const rawDpr = window.devicePixelRatio || 1;
    const isPhone = window.innerWidth <= 768;
    const isUltra4K = window.innerWidth >= 2560 || window.innerHeight >= 1440;
    // Full crisp Retina MSAA (2.0x on MacBooks/desktops, up to 2.5x on 3x phones, 1.75x on 4K high-Hz)
    const maxDpr = isPhone ? 2.5 : isUltra4K && this.detectedHz >= 115 ? 1.75 : 2.0;
    return Math.min(rawDpr, maxDpr);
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

  /**
   * Caches document-relative coordinates of the 4 3D DOM slots so RAF never calls
   * getBoundingClientRect() during scroll (eliminates layout thrash & compositor judder).
   */
  private refreshSlotCache(): void {
    const scrollY = window.scrollY;
    const keys: Array<0 | 1 | 2 | 5> = [0, 1, 2, 5];
    let foundAny = false;
    for (const k of keys) {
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

  private getSlotViewportBox(
    sec: 0 | 1 | 2 | 5
  ): { top: number; bottom: number; left: number; right: number; width: number; height: number } | null {
    if (!this.slotCacheValid) this.refreshSlotCache();
    const cached = this.slotLayoutCache[sec];
    if (!cached) return null;
    const top = cached.docTop - window.scrollY;
    return {
      top,
      bottom: top + cached.height,
      left: cached.left,
      right: cached.left + cached.width,
      width: cached.width,
      height: cached.height,
    };
  }

  private isStackedLayout(w: number, h: number): boolean {
    const aspect = w / Math.max(1, h);
    if (h <= 540 && aspect >= 1.15) return false; // landscape phone stays 2-column
    return w <= 1024 || aspect < 1.05;
  }

  private getActiveSlotRect(): {
    sec: 0 | 1 | 2 | 5;
    rect: { top: number; bottom: number; left: number; right: number; width: number; height: number };
    visiblePx: number;
    stacked: boolean;
  } | null {
    const w = window.innerWidth;
    const h = Math.max(1, window.innerHeight);
    const stacked = this.isStackedLayout(w, h);
    const candidates: Array<0 | 1 | 2 | 5> = [0, 1, 2, 5];

    if (stacked) {
      let best: {
        sec: 0 | 1 | 2 | 5;
        rect: { top: number; bottom: number; left: number; right: number; width: number; height: number };
        visiblePx: number;
        stacked: boolean;
      } | null = null;
      for (const s of candidates) {
        const box = this.getSlotViewportBox(s);
        if (!box) continue;
        const visiblePx = Math.max(0, Math.min(h, box.bottom) - Math.max(0, box.top));
        if (!best || visiblePx > best.visiblePx) {
          best = { sec: s, rect: box, visiblePx, stacked: true };
        }
      }
      return best;
    }

    const s = this.cur.section;
    const targetSec: 0 | 1 | 2 | 5 =
      s < 0.55 ? 0 : s < 1.55 ? 1 : s < 3.4 ? 2 : 5;
    const box = this.getSlotViewportBox(targetSec);
    if (!box) return null;
    const visiblePx = Math.max(0, Math.min(h, box.bottom) - Math.max(0, box.top));
    return { sec: targetSec, rect: box, visiblePx, stacked: false };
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
    if (aspect < 0.65) return 44; // Mobile portrait phones
    if (aspect < 0.85) return 40; // Tall portrait tablets / phablets
    if (aspect < 1.05) return 38; // Square / portrait monitors
    if (window.innerHeight <= 540 && aspect >= 1.15) return 36; // Landscape phones
    return 34; // Standard 16:9, 16:10, Ultrawide displays
  }

  private initRenderer(): void {
    const renderer = new THREE.WebGLRenderer({
      canvas: this.canvas,
      antialias: true,
      alpha: true,
      powerPreference: 'high-performance',
      stencil: false,
    });

    const dpr = this.computeTargetDpr();
    this.telemetry.dpr = dpr;
    renderer.setPixelRatio(dpr);
    renderer.setSize(window.innerWidth, window.innerHeight, false);
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.02;
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer = renderer;
  }

  private initScene(): void {
    this.scene = new THREE.Scene();
    const aspect = window.innerWidth / Math.max(1, window.innerHeight);
    this.camera = new THREE.PerspectiveCamera(
      this.computeAdaptiveFov(aspect),
      aspect,
      0.1,
      50
    );
    const initialPose = this.getTargetPose(0);
    this.cur.camX = initialPose.camX;
    this.cur.camY = initialPose.camY;
    this.cur.camZ = initialPose.camZ + 0.8;
    this.cur.lookX = initialPose.lookX;
    this.cur.lookY = initialPose.lookY;
    this.cur.lookZ = initialPose.lookZ;
    this.cur.viewOffsetX = initialPose.viewOffsetX;
    this.cur.viewOffsetY = initialPose.viewOffsetY;
    this.applyCameraViewOffset(
      window.innerWidth,
      Math.max(1, window.innerHeight),
      this.cur.viewOffsetX,
      this.cur.viewOffsetY
    );
    this.camera.position.set(this.cur.camX, this.cur.camY, this.cur.camZ);
    this.camera.lookAt(this.cur.lookX, this.cur.lookY, this.cur.lookZ);
    this.scene.add(this.worldRoot);

    this.hemiLight = new THREE.HemisphereLight(0xffffff, 0xa8a8b2, 0.72);
    this.scene.add(this.hemiLight);

    this.keyLight = new THREE.DirectionalLight(0xffffff, 2.25);
    this.keyLight.position.set(3.2, 7.2, 5.8);
    this.keyLight.castShadow = true;
    // Crisp 2048px soft studio shadow map eliminates jagged shadow edges on Retina displays
    const shadowRes = window.innerWidth <= 768 ? 1024 : 2048;
    this.keyLight.shadow.mapSize.set(shadowRes, shadowRes);
    this.keyLight.shadow.camera.near = 1.0;
    this.keyLight.shadow.camera.far = 22.0;
    this.keyLight.shadow.camera.left = -5.5;
    this.keyLight.shadow.camera.right = 5.5;
    this.keyLight.shadow.camera.top = 5.0;
    this.keyLight.shadow.camera.bottom = -4.5;
    this.keyLight.shadow.bias = -0.0006;
    this.keyLight.shadow.normalBias = 0.025;
    this.keyLight.shadow.radius = 3.5;
    this.scene.add(this.keyLight);

    this.leftFillLight = new THREE.DirectionalLight(0xf2f2f5, 0.78);
    this.leftFillLight.position.set(-6.2, 2.2, 3.0);
    this.scene.add(this.leftFillLight);

    this.rimLight = new THREE.DirectionalLight(0xffffff, 1.25);
    this.rimLight.position.set(-2.0, 4.5, -5.5);
    this.scene.add(this.rimLight);

    this.shadowFloorMat = new THREE.ShadowMaterial({ opacity: 0.16 });
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(18, 12), this.shadowFloorMat);
    floor.rotation.x = -Math.PI / 2;
    floor.position.set(0, -1.46, 0);
    floor.receiveShadow = true;
    this.worldRoot.add(floor);

    this.pmremGenerator = new THREE.PMREMGenerator(this.renderer);
    this.pmremGenerator.compileEquirectangularShader();

    this.dracoLoader = new DRACOLoader();
    this.dracoLoader.setDecoderPath(assetUrl('draco/'));
    this.dracoLoader.preload();

    this.gltfLoader = new GLTFLoader();
    this.gltfLoader.setDRACOLoader(this.dracoLoader);
  }

  private loadAssets(): void {
    const texLoader = new THREE.TextureLoader();

    // Load Light Studio Environment
    texLoader.load(assetUrl('assets/studio-env.webp'), (tex) => {
      if (this.disposed) {
        tex.dispose();
        return;
      }
      tex.mapping = THREE.EquirectangularReflectionMapping;
      tex.colorSpace = THREE.SRGBColorSpace;
      this.envLightRT = this.pmremGenerator.fromEquirectangular(tex);
      tex.dispose();
      this.applyThemeLook(stageBridge.state.theme, true);
      this.wake();
    });

    // Load High-Contrast Dark Obsidian Studio Environment (eliminates gray washed-out dark models!)
    texLoader.load(assetUrl('assets/studio-env-dark.webp'), (tex) => {
      if (this.disposed) {
        tex.dispose();
        return;
      }
      tex.mapping = THREE.EquirectangularReflectionMapping;
      tex.colorSpace = THREE.SRGBColorSpace;
      this.envDarkRT = this.pmremGenerator.fromEquirectangular(tex);
      tex.dispose();
      this.applyThemeLook(stageBridge.state.theme, true);
      this.wake();
    });

    this.gltfLoader.load(
      assetUrl('models/dockflow-stage.glb'),
      (gltf) => {
        if (this.disposed) return;
        const root = gltf.scene;
        this.tuneSolidMaterials(root);
        this.stageGroup = root;
        this.worldRoot.add(root);

        this.dockRoot = root.getObjectByName('Dock_Root') || null;
        this.winPrimary = root.getObjectByName('Window_Primary') || null;
        this.winSecondary = root.getObjectByName('Window_Secondary') || null;
        this.winTertiary = root.getObjectByName('Window_Tertiary') || null;

        this.dockDots = [];
        for (let i = 0; i < 6; i++) {
          const dot = root.getObjectByName(`Dock_Dot_${i}`) as THREE.Mesh | undefined;
          if (dot) {
            dot.material = new THREE.MeshStandardMaterial({
              color: new THREE.Color(0x18181b),
              roughness: 0.25,
              metalness: 0.15,
            });
            dot.castShadow = false;
            dot.receiveShadow = true;
            this.dockDots.push(dot);
          }
        }

        this.dockIcons = [];
        this.iconHitMeshes = [];
        DOCK_ICON_META.forEach((meta, idx) => {
          const iconObj = root.getObjectByName(meta.name);
          if (iconObj) {
            iconObj.userData.baseY = iconObj.position.y;
            iconObj.userData.dockIndex = idx;
            iconObj.traverse((child) => {
              if (child instanceof THREE.Mesh) {
                child.userData.dockIndex = idx;
                this.iconHitMeshes.push(child);
              }
            });
            this.dockIcons.push(iconObj);
          }
        });

        this.applyThemeLook(stageBridge.state.theme, true);
        this.telemetry.modelsLoaded.push('dockflow-stage.glb');
        this.callbacks.onHeroReady?.();
        this.wake();

        const loadSecondary = () => {
          if (!this.disposed) {
            this.loadGenieModel();
            this.loadIconSculpture();
          }
        };
        const ric = (
          window as unknown as { requestIdleCallback?: (cb: () => void) => void }
        ).requestIdleCallback;
        if (ric) ric(loadSecondary);
        else globalThis.setTimeout(loadSecondary, 90);
      },
      undefined,
      () => {
        this.callbacks.onWebGLError?.();
      }
    );
  }

  private tuneSolidMaterials(root: THREE.Object3D): void {
    const maxAniso = Math.min(16, this.renderer.capabilities.getMaxAnisotropy());
    root.traverse((obj) => {
      if (!(obj instanceof THREE.Mesh)) return;
      obj.castShadow = true;
      obj.receiveShadow = true;
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      mats.forEach((m) => {
        if (m instanceof THREE.MeshStandardMaterial) {
          m.transparent = false;
          m.opacity = 1.0;
          m.depthWrite = true;
          if (m.map) {
            m.map.anisotropy = maxAniso;
            m.map.minFilter = THREE.LinearMipmapLinearFilter;
            m.map.magFilter = THREE.LinearFilter;
            m.map.needsUpdate = true;
          }
          if (!m.userData.origColor) {
            m.userData.origColor = m.color.clone();
            m.userData.origRoughness = m.roughness;
            m.userData.origMetalness = m.metalness;
          }
        }
      });
    });
  }

  /**
   * Adapts 3D environment reflections & material contrast per theme so dark-mode models
   * look deep anodized Space-Black + crisp Studio Porcelain instead of washed-out gray!
   */
  private applyThemeLook(theme: ResolvedTheme, force = false): void {
    if (!force && this.appliedTheme === theme) return;
    this.appliedTheme = theme;
    const isDark = theme === 'dark';

    if (isDark && this.envDarkRT) {
      this.scene.environment = this.envDarkRT.texture;
    } else if (this.envLightRT) {
      this.scene.environment = this.envLightRT.texture;
    }

    this.renderer.toneMappingExposure = isDark ? 0.96 : 1.02;
    this.hemiLight.intensity = isDark ? 0.22 : 0.72;
    this.hemiLight.groundColor.setHex(isDark ? 0x09090b : 0xa8a8b2);
    this.keyLight.intensity = isDark ? 2.55 : 2.25;
    this.leftFillLight.intensity = isDark ? 0.42 : 0.78;
    this.rimLight.intensity = isDark ? 2.2 : 1.25;
    this.shadowFloorMat.opacity = isDark ? 0.55 : 0.16;

    const adjustGroup = (grp: THREE.Object3D | null) => {
      if (!grp) return;
      grp.traverse((obj) => {
        if (!(obj instanceof THREE.Mesh)) return;
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        mats.forEach((m) => {
          if (!(m instanceof THREE.MeshStandardMaterial) || !m.userData.origColor) return;
          const orig = m.userData.origColor as THREE.Color;
          const lum = 0.299 * orig.r + 0.587 * orig.g + 0.114 * orig.b;
          const maxC = Math.max(orig.r, orig.g, orig.b);
          const minC = Math.min(orig.r, orig.g, orig.b);
          const isChromatic = maxC - minC > 0.12; // preserve red/yellow/green traffic lights

          if (isDark && !isChromatic) {
            if (lum < 0.25) {
              // Deep rich anodized Space-Black (zero gray washout!)
              m.color.setRGB(0.032, 0.033, 0.038);
              m.roughness = 0.22;
              m.metalness = 0.48;
              m.envMapIntensity = 1.35;
            } else if (lum < 0.78) {
              // Crisp dark brushed titanium accent
              m.color.setRGB(0.14, 0.145, 0.16);
              m.roughness = 0.24;
              m.metalness = 0.86;
              m.envMapIntensity = 1.45;
            } else {
              // Crisp bright studio alabaster contrast face
              m.color.setRGB(0.86, 0.86, 0.88);
              m.roughness = 0.28;
              m.metalness = 0.06;
              m.envMapIntensity = 0.85;
            }
          } else {
            m.color.copy(orig);
            m.roughness = m.userData.origRoughness as number;
            m.metalness = m.userData.origMetalness as number;
            m.envMapIntensity = 0.72;
          }
        });
      });
    };

    adjustGroup(this.stageGroup);
    adjustGroup(this.iconGroup);
  }

  private loadGenieModel(): void {
    this.gltfLoader.load(assetUrl('models/genie-window.glb'), (gltf) => {
      if (this.disposed) return;
      const grp = gltf.scene;
      this.genieTexture = createSolidGenieTexture(
        this.renderer.capabilities.getMaxAnisotropy()
      );

      grp.traverse((obj) => {
        if (obj instanceof THREE.Mesh) {
          if (obj.geometry) {
            obj.geometry.morphAttributes = {};
          }
          delete obj.morphTargetDictionary;
          delete obj.morphTargetInfluences;
          const mat = new THREE.MeshStandardMaterial({
            map: this.genieTexture,
            color: new THREE.Color(0xffffff),
            metalness: 0.04,
            roughness: 0.34,
            envMapIntensity: 0.65,
          });
          attachSmoothGpuGenieShader(mat, this.genieProgressUniform);
          obj.material = mat;
          obj.castShadow = true;
          obj.receiveShadow = true;
          obj.frustumCulled = false;
          this.genieMesh = obj;
        }
      });

      grp.position.set(0.15, 0.60, 0.15);
      grp.visible = false;
      this.genieGroup = grp;
      this.worldRoot.add(grp);
      this.telemetry.modelsLoaded.push('genie-window.glb');
      this.wake();
    });
  }

  private loadIconSculpture(): void {
    this.gltfLoader.load(assetUrl('models/dockflow-icon.glb'), (gltf) => {
      if (this.disposed) return;
      const grp = gltf.scene;
      this.tuneSolidMaterials(grp);
      grp.visible = false;
      grp.position.set(0.12, 0.02, 0.15);
      this.iconGroup = grp;
      this.worldRoot.add(grp);
      this.applyThemeLook(stageBridge.state.theme, true);
      this.telemetry.modelsLoaded.push('dockflow-icon.glb');
      this.wake();
    });
  }

  private bindEvents(): void {
    this.unsubscribeBridge = stageBridge.subscribe(() => {
      if (stageBridge.state.theme !== this.appliedTheme) {
        this.applyThemeLook(stageBridge.state.theme);
      }
      if (stageBridge.state.hapticPulseCount !== this.lastPulseSeen) {
        this.lastPulseSeen = stageBridge.state.hapticPulseCount;
        this.cur.hapticPulse = 1.0;
        for (let i = 0; i < this.iconBounce.length; i++) {
          this.iconBounce[i] = Math.max(this.iconBounce[i], 0.42 + (i % 2) * 0.18);
        }
      }
      if (stageBridge.state.bounceSeq !== this.lastBounceSeq) {
        this.lastBounceSeq = stageBridge.state.bounceSeq;
        const idx = stageBridge.state.bounceIconIndex;
        if (idx >= 0 && idx < this.iconBounce.length) {
          this.iconBounce[idx] = 1.0;
        }
      }
      this.wake();
    });

    stageBridge.renderSync = () => this.renderFrameNow();

    window.addEventListener('resize', this.handleResize, { passive: true });
    window.addEventListener('scroll', this.handleScrollWake, { passive: true });
    window.addEventListener('touchmove', this.handleScrollWake, { passive: true });
    window.addEventListener('wheel', this.handleScrollWake, { passive: true });
    window.addEventListener('pointermove', this.handlePointerMove, { passive: true });
    window.addEventListener('pointerdown', this.handlePointerDown, { passive: true });
    window.addEventListener('pointerup', this.handlePointerUp, { passive: true });
    window.addEventListener('click', this.handleStageClick);
    document.addEventListener('visibilitychange', this.handleVisibility);

    // Refresh cached DOM slot coordinates when fonts or dynamic panel heights change (zero per-frame reflow)
    document.fonts?.ready.then(() => {
      if (!this.disposed) {
        this.refreshSlotCache();
        this.wake();
      }
    });
    if (typeof ResizeObserver !== 'undefined' && document.body) {
      this.resizeObserver = new ResizeObserver(() => {
        if (!this.disposed) {
          this.slotCacheValid = false;
          this.refreshSlotCache();
          this.wake();
        }
      });
      this.resizeObserver.observe(document.body);
    }
  }

  private handleScrollWake = (): void => {
    this.scrollActiveUntil = performance.now() + 260;
    this.wake();
  };

  /** Executes one synchronized WebGL frame right inside smoothScroll's RAF tick (0-frame lag). */
  public renderFrameNow(): void {
    if (this.disposed || !this.isVisible) return;
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    this.scrollActiveUntil = performance.now() + 220;
    this.tick(performance.now());
  }

  private handlePointerMove = (e: PointerEvent): void => {
    const w = Math.max(1, window.innerWidth);
    const h = Math.max(1, window.innerHeight);
    const nx = (e.clientX / w) * 2 - 1;
    const ny = (e.clientY / h) * 2 - 1;
    this.pointerNDC.set(nx, -ny);

    if (this.draggingMonolith) {
      const dx = (e.clientX - this.dragStartX) / Math.max(200, w * 0.32);
      const dy = (e.clientY - this.dragStartY) / Math.max(200, h * 0.32);
      if (Math.hypot(e.clientX - this.dragStartX, e.clientY - this.dragStartY) > 5) {
        this.pointerMovedDuringDrag = true;
      }
      stageBridge.update({
        monolithDragY: clamp(this.dragBaseY + dx * 1.25, -1.1, 1.1),
        monolithDragX: clamp(this.dragBaseX + dy * 0.72, -0.62, 0.62),
        pointerX: nx,
        pointerY: ny,
      });
      return;
    }

    if (this.pointerDownOnStage) {
      const dist = Math.hypot(e.clientX - this.dragStartX, e.clientY - this.dragStartY);
      if (dist > 5) {
        this.draggingStage = true;
        this.pointerMovedDuringDrag = true;
        document.body.style.cursor = 'grabbing';
      }
      if (this.draggingStage) {
        const dx = (e.clientX - this.dragStartX) / Math.max(220, w * 0.36);
        const dy = (e.clientY - this.dragStartY) / Math.max(220, h * 0.36);
        this.targetStageDragY = clamp(this.dragBaseY + dx * 0.78, -0.52, 0.52);
        this.targetStageDragX = clamp(this.dragBaseX + dy * 0.38, -0.26, 0.26);
        this.wake();
        return;
      }
    }

    if (e.pointerType === 'touch') return;

    stageBridge.update({ pointerX: nx, pointerY: ny });

    const activeSlot = this.getActiveSlotRect();
    const inActiveSlot =
      activeSlot !== null &&
      activeSlot.visiblePx > 40 &&
      e.clientX >= activeSlot.rect.left - 12 &&
      e.clientX <= activeSlot.rect.right + 12 &&
      e.clientY >= activeSlot.rect.top - 12 &&
      e.clientY <= activeSlot.rect.bottom + 12;

    if (
      this.cur.section < 2.65 &&
      this.iconHitMeshes.length > 0 &&
      !isInteractiveDOMTarget(e.target)
    ) {
      this.raycaster.setFromCamera(this.pointerNDC, this.camera);
      const hits = this.raycaster.intersectObjects(this.iconHitMeshes, false);
      const hitIdx = hits.length > 0 ? (hits[0].object.userData.dockIndex as number) : -1;

      if (hitIdx !== this.hoveredIconIdx) {
        this.hoveredIconIdx = hitIdx;
        document.body.style.cursor = hitIdx >= 0 ? 'pointer' : inActiveSlot ? 'grab' : '';
        this.emitDockTooltip(hitIdx);
        this.wake();
      } else if (hitIdx >= 0) {
        this.emitDockTooltip(hitIdx);
      } else {
        document.body.style.cursor = inActiveSlot ? 'grab' : '';
      }
    } else {
      if (this.hoveredIconIdx !== -1) {
        this.hoveredIconIdx = -1;
        stageBridge.update({ hoveredDock: null }, true);
        this.wake();
      }
      document.body.style.cursor =
        inActiveSlot && !isInteractiveDOMTarget(e.target) ? 'grab' : '';
    }
  };

  private handlePointerDown = (e: PointerEvent): void => {
    if (isInteractiveDOMTarget(e.target)) return;
    this.pointerMovedDuringDrag = false;
    const activeSlot = this.getActiveSlotRect();
    if (!activeSlot || activeSlot.visiblePx <= 40) return;

    const r = activeSlot.rect;
    const pad = 28;
    const insideSlot =
      e.clientX >= r.left - pad &&
      e.clientX <= r.right + pad &&
      e.clientY >= r.top - pad &&
      e.clientY <= r.bottom + pad;
    if (!insideSlot) return;

    if (activeSlot.sec === 5 || this.cur.section > 4.2) {
      this.draggingMonolith = true;
      this.dragStartX = e.clientX;
      this.dragStartY = e.clientY;
      this.dragBaseY = stageBridge.state.monolithDragY;
      this.dragBaseX = stageBridge.state.monolithDragX;
      document.body.style.cursor = 'grabbing';
      stageBridge.update({ monolithDragging: true }, true);
    } else if (this.cur.section < 2.8 || activeSlot.stacked) {
      this.pointerDownOnStage = true;
      this.dragStartX = e.clientX;
      this.dragStartY = e.clientY;
      this.dragBaseY = this.cur.stageDragY;
      this.dragBaseX = this.cur.stageDragX;
    }
  };

  private handlePointerUp = (): void => {
    if (this.draggingMonolith) {
      this.draggingMonolith = false;
      document.body.style.cursor = '';
      stageBridge.update(
        { monolithDragging: false, monolithDragX: 0, monolithDragY: 0 },
        true
      );
    }
    if (this.pointerDownOnStage || this.draggingStage) {
      this.pointerDownOnStage = false;
      this.draggingStage = false;
      this.targetStageDragX = 0;
      this.targetStageDragY = 0;
      document.body.style.cursor = '';
      this.wake();
    }
  };

  private handleStageClick = (e: MouseEvent): void => {
    if (this.pointerMovedDuringDrag) {
      this.pointerMovedDuringDrag = false;
      return;
    }
    if (isInteractiveDOMTarget(e.target)) return;
    const activeSlot = this.getActiveSlotRect();
    if (activeSlot?.stacked && activeSlot.sec === 5) return;
    if (!activeSlot?.stacked && this.cur.section >= 2.65) return;
    if (this.iconHitMeshes.length === 0) return;

    let idx = this.hoveredIconIdx;
    if (idx < 0) {
      const w = Math.max(1, window.innerWidth);
      const h = Math.max(1, window.innerHeight);
      this.pointerNDC.set((e.clientX / w) * 2 - 1, -((e.clientY / h) * 2 - 1));
      this.raycaster.setFromCamera(this.pointerNDC, this.camera);
      const hits = this.raycaster.intersectObjects(this.iconHitMeshes, false);
      idx = hits.length > 0 ? (hits[0].object.userData.dockIndex as number) : -1;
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
          true
        );
      } else {
        const toggle =
          stageBridge.state.smartCloseScenario === 'excluded'
            ? !stageBridge.state.smartCloseClosed
            : true;
        stageBridge.update(
          { smartCloseScenario: 'excluded', smartCloseClosed: toggle },
          true
        );
      }
      stageBridge.triggerHapticPulse();
      return;
    }

    if (idx === 2) {
      const curGenie =
        stageBridge.state.genieManualTarget !== null
          ? stageBridge.state.genieManualTarget
          : stageBridge.state.genieScrollProgress;
      stageBridge.update({ genieManualTarget: curGenie > 0.5 ? 0 : 1 }, true);
      stageBridge.triggerHapticPulse();
    } else {
      const nextFocus = stageBridge.state.focusedIconIndex === idx ? -1 : idx;
      stageBridge.update({ focusedIconIndex: nextFocus, genieManualTarget: null }, true);
      stageBridge.triggerHapticPulse();
    }
  };

  private emitDockTooltip(idx: number): void {
    if (idx < 0 || idx >= this.dockIcons.length) {
      if (stageBridge.state.hoveredDock !== null) {
        stageBridge.update({ hoveredDock: null }, true);
      }
      return;
    }
    const icon = this.dockIcons[idx];
    icon.getWorldPosition(this.tempVec3);
    this.tempVec3.y += 0.54;
    this.tempVec3.project(this.camera);

    const screenX = (this.tempVec3.x * 0.5 + 0.5) * window.innerWidth;
    const screenY = (-this.tempVec3.y * 0.5 + 0.5) * window.innerHeight;
    const meta = DOCK_ICON_META[idx];
    const nextTip: DockHoverTooltip = {
      index: idx,
      name: meta.label,
      hint: meta.hint,
      screenX,
      screenY,
    };
    stageBridge.update({ hoveredDock: nextTip }, true);
  }

  private handleResize = (): void => {
    if (this.disposed) return;
    const w = window.innerWidth;
    const h = Math.max(1, window.innerHeight);
    const aspect = w / h;
    const dpr = this.computeTargetDpr();
    this.telemetry.dpr = dpr;
    this.renderer.setPixelRatio(dpr);
    this.renderer.setSize(w, h, false);
    this.camera.aspect = aspect;
    this.camera.fov = this.computeAdaptiveFov(aspect);
    this.slotCacheValid = false;
    this.refreshSlotCache();
    this.lastAppliedViewW = 0;
    this.camera.clearViewOffset();
    this.camera.updateProjectionMatrix();
    this.wake();
  };

  private handleVisibility = (): void => {
    this.isVisible = document.visibilityState === 'visible';
    if (!this.isVisible && this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
      this.telemetry.isRunning = false;
      this.syncCanvasAttributes(true);
    } else if (this.isVisible) {
      this.wake();
    }
  };

  public wake(): void {
    if (this.disposed || !this.isVisible) return;
    if (this.rafId === null) {
      this.lastTickTime = performance.now();
      this.telemetry.isRunning = true;
      this.rafId = requestAnimationFrame(this.tick);
    }
  }

  private syncCanvasAttributes(force = false): void {
    const now = performance.now();
    if (!force && now - this.lastAttrSync < 260) return;
    this.lastAttrSync = now;
    const ds = this.canvas.dataset;
    ds.rafActive = String(this.telemetry.isRunning);
    ds.drawCalls = String(this.telemetry.drawCalls);
    ds.triangles = String(this.telemetry.triangles);
    ds.frameMs = String(this.telemetry.lastFrameMs);
    ds.fps = String(this.measuredFps);
    ds.hz = String(this.detectedHz);
    ds.dpr = String(this.telemetry.dpr);
    ds.models = this.telemetry.modelsLoaded.join(',');
  }

  private getTargetPose(sec: number) {
    const w = Math.max(1, window.innerWidth);
    const h = Math.max(1, window.innerHeight);
    const halfTanV = Math.tan((this.camera.fov * Math.PI) / 360);
    const stacked = this.isStackedLayout(w, h);
    if (!this.slotCacheValid) this.refreshSlotCache();

    if (stacked) {
      const activeSlot = this.getActiveSlotRect();
      const effSec = activeSlot ? activeSlot.sec : 0;
      const isHero = effSec === 0;
      const isDownload = effSec === 5;
      const subjectW = isDownload ? 2.55 : isHero ? 6.55 : 5.75;
      const subjectH = isDownload ? 2.55 : isHero ? 3.85 : 3.55;
      const lookX = isDownload ? 0.12 : isHero ? 0.10 : 0.0;
      const lookY = isDownload ? 0.02 : isHero ? 0.16 : -0.06;
      const lookZ = isDownload ? 0.15 : 0.0;
      const camY = lookY + (isDownload ? 0.18 : 0.56);

      let slotW = w - 28;
      let slotH = Math.max(190, h * 0.30);
      let slotCenterX = w * 0.5;
      let slotCenterY = h * 0.24;

      if (activeSlot && activeSlot.rect.width > 40) {
        const r = activeSlot.rect;
        const pillReserve = effSec === 0 ? 6 : 52;
        slotW = Math.max(180, r.width);
        slotH = Math.max(145, r.height - pillReserve);
        slotCenterX = r.left + r.width * 0.5;
        slotCenterY = r.top + slotH * 0.5;
      }

      const zForW = (subjectW * h) / (2 * halfTanV * Math.max(160, slotW * 0.90));
      const zForH = (subjectH * h) / (2 * halfTanV * Math.max(135, slotH * 0.86));
      const camZ = clamp(Math.max(zForW, zForH), 5.8, 26.0);

      return {
        camX: lookX,
        camY,
        camZ,
        lookX,
        lookY,
        lookZ,
        viewOffsetX: w * 0.5 - slotCenterX,
        viewOffsetY: h * 0.5 - slotCenterY,
        stacked: true,
        activeSlotSec: activeSlot?.sec ?? -1,
        slotVisiblePx: activeSlot?.visiblePx ?? 0,
      };
    }

    // Desktop & Landscape: 100% C2-continuous smoothstep blends (ZERO discrete snaps on scroll!)
    const clamped = clamp(sec, 0, 5);
    const heroToMid = smoothstep(0.18, 0.88, clamped);
    const midToDownload = smoothstep(3.65, 4.78, clamped);

    const subjectW = lerp(lerp(6.55, 5.75, heroToMid), 2.55, midToDownload);
    const subjectH = lerp(lerp(3.85, 3.55, heroToMid), 2.55, midToDownload);
    const lookX = lerp(lerp(0.10, 0.0, heroToMid), 0.12, midToDownload);
    const lookY = lerp(lerp(0.16, -0.06, heroToMid), 0.02, midToDownload);
    const lookZ = lerp(0.0, 0.15, midToDownload);
    const camY = lookY + lerp(0.56, 0.18, midToDownload);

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
    const camZ = clamp(Math.max(zForW, zForH), 5.8, 26.0);

    return {
      camX: lookX,
      camY,
      camZ,
      lookX,
      lookY,
      lookZ,
      viewOffsetX: w * 0.5 - slotCenterX,
      viewOffsetY: h * 0.5 - slotCenterY,
      stacked: false,
      activeSlotSec: clamped < 0.55 ? 0 : clamped < 1.55 ? 1 : clamped < 3.4 ? 2 : 5,
      slotVisiblePx: h,
    };
  }

  private tick = (now: number): void => {
    this.rafId = null;
    if (this.disposed || !this.isVisible) {
      this.telemetry.isRunning = false;
      return;
    }

    const rawDtMs = now - this.lastTickTime;
    // Detect real monitor refresh rate (60 / 120 / 144 / 165 / 240+ Hz) from initial RAF intervals
    if (this.hzDeltas.length < 16 && rawDtMs > 2.0 && rawDtMs < 25.0) {
      this.hzDeltas.push(rawDtMs);
      if (this.hzDeltas.length === 16) {
        const sorted = [...this.hzDeltas].sort((a, b) => a - b);
        const medianMs = sorted[8];
        const estHz = Math.round(1000 / medianMs);
        this.detectedHz = estHz >= 210 ? 240 : estHz >= 155 ? 165 : estHz >= 132 ? 144 : estHz >= 105 ? 120 : 60;
        const nextDpr = this.computeTargetDpr();
        if (Math.abs(nextDpr - this.telemetry.dpr) > 0.01) {
          this.telemetry.dpr = nextDpr;
          this.renderer.setPixelRatio(nextDpr);
        }
      }
    }

    // Sub-millisecond floor (0.0005s) supports 144Hz / 165Hz / 240Hz / 360Hz displays cleanly
    const dt = Math.min(0.05, Math.max(0.0005, rawDtMs / 1000));
    this.lastTickTime = now;

    // Silky, unhurried damping rates synchronized with smooth inertial scroll
    const damp = this.reducedMotion ? 1.0 : 1 - Math.exp(-5.0 * dt);
    const fastDamp = this.reducedMotion ? 1.0 : 1 - Math.exp(-6.8 * dt);

    if (this.introActive) {
      if (this.introStartTime === 0) this.introStartTime = now;
      this.introProgress = Math.min(1, (now - this.introStartTime) / 1400);
      if (this.introProgress >= 1) this.introActive = false;
    }
    const introEase = 1 - Math.pow(1 - this.introProgress, 3);

    const st = stageBridge.state;
    const isDark = st.theme === 'dark';

    const targetGenie =
      st.genieManualTarget !== null ? st.genieManualTarget : st.genieScrollProgress;
    const targetClosed = st.smartCloseClosed ? 1 : 0;
    const targetExcluded = st.smartCloseScenario === 'excluded' ? 1 : 0;
    const targetPtrX = this.reducedMotion ? 0 : st.pointerX;
    const targetPtrY = this.reducedMotion ? 0 : st.pointerY;
    const focusTargetX =
      st.focusedIconIndex >= 0 ? (st.focusedIconIndex - 2.5) * 0.28 : 0;

    let maxDelta = 0;
    const track = (curVal: number, targetVal: number, factor: number): number => {
      const next = lerp(curVal, targetVal, factor);
      maxDelta = Math.max(maxDelta, Math.abs(targetVal - next));
      return next;
    };

    this.cur.section = track(this.cur.section, st.scrollSection, damp);
    this.cur.pointerX = track(this.cur.pointerX, targetPtrX, damp * 0.8);
    this.cur.pointerY = track(this.cur.pointerY, targetPtrY, damp * 0.8);
    this.cur.genie = track(this.cur.genie, targetGenie, fastDamp);
    this.cur.smartClosed = track(this.cur.smartClosed, targetClosed, fastDamp);
    this.cur.smartIsExcluded = track(this.cur.smartIsExcluded, targetExcluded, fastDamp);
    this.cur.focusShiftX = track(this.cur.focusShiftX, focusTargetX, damp);
    this.cur.dragRotX = track(this.cur.dragRotX, st.monolithDragX, fastDamp);
    this.cur.dragRotY = track(this.cur.dragRotY, st.monolithDragY, fastDamp);
    this.cur.stageDragX = track(this.cur.stageDragX, this.targetStageDragX, fastDamp);
    this.cur.stageDragY = track(this.cur.stageDragY, this.targetStageDragY, fastDamp);

    if (this.cur.hapticPulse > 0.001) {
      this.cur.hapticPulse *= Math.exp(-3.8 * dt);
      if (this.cur.hapticPulse < 0.002) this.cur.hapticPulse = 0;
      maxDelta = Math.max(maxDelta, this.cur.hapticPulse);
    }

    const pose = this.getTargetPose(this.cur.section);
    const introCamZ = (1 - introEase) * 1.05;
    const introCamY = (1 - introEase) * 0.20;
    const w = Math.max(1, window.innerWidth);
    const h = Math.max(1, window.innerHeight);

    const slotSwitchedOnStacked =
      pose.stacked && pose.activeSlotSec !== this.lastStackedSlotSec;
    if (pose.stacked) {
      this.lastStackedSlotSec = pose.activeSlotSec;
    }

    if (slotSwitchedOnStacked) {
      this.cur.camX = pose.camX;
      this.cur.camY = pose.camY;
      this.cur.camZ = pose.camZ;
      this.cur.lookX = pose.lookX;
      this.cur.lookY = pose.lookY;
      this.cur.lookZ = pose.lookZ;
      this.cur.viewOffsetX = pose.viewOffsetX;
      this.cur.viewOffsetY = pose.viewOffsetY;
    } else {
      const camDamp = pose.stacked ? Math.min(1, fastDamp * 1.5) : damp;
      this.cur.camX = track(this.cur.camX, pose.camX + this.cur.pointerX * 0.16, camDamp);
      this.cur.camY = track(this.cur.camY, pose.camY - this.cur.pointerY * 0.10 + introCamY, camDamp);
      this.cur.camZ = track(this.cur.camZ, pose.camZ + introCamZ, camDamp);
      this.cur.lookX = track(this.cur.lookX, pose.lookX, camDamp);
      this.cur.lookY = track(this.cur.lookY, pose.lookY, camDamp);
      this.cur.lookZ = track(this.cur.lookZ, pose.lookZ, camDamp);
      // On stacked/mobile scroll, track the exact scrolling DOM slot 1:1 so 3D never slides behind cards!
      if (pose.stacked) {
        this.cur.viewOffsetX = pose.viewOffsetX;
        this.cur.viewOffsetY = pose.viewOffsetY;
      } else {
        this.cur.viewOffsetX = track(this.cur.viewOffsetX, pose.viewOffsetX, fastDamp);
        this.cur.viewOffsetY = track(this.cur.viewOffsetY, pose.viewOffsetY, fastDamp);
      }
    }

    this.applyCameraViewOffset(w, h, this.cur.viewOffsetX, this.cur.viewOffsetY);
    this.camera.position.set(this.cur.camX, this.cur.camY, this.cur.camZ);
    this.camera.lookAt(this.cur.lookX, this.cur.lookY, this.cur.lookZ);

    this.keyLight.position.x = 3.2 - (1 - introEase) * 2.8 + Math.sin(this.cur.section * 0.8) * 1.2;

    const s = this.cur.section;
    const heroManualGenie = st.genieManualTarget !== null && s < 0.65 ? 1 : 0;
    let genieBlend = Math.max(
      heroManualGenie,
      smoothstep(0.42, 0.78, s) * (1 - smoothstep(1.38, 1.76, s))
    );
    let smartBlend =
      smoothstep(1.52, 1.92, s) * (1 - smoothstep(2.40, 2.82, s));
    let stageExit = smoothstep(2.48, 2.95, s);
    let downloadBlend = smoothstep(4.32, 4.78, s);

    if (pose.stacked) {
      const hasVisibleSlot = pose.slotVisiblePx > 12;
      if (!hasVisibleSlot) {
        stageExit = 1;
        genieBlend = 0;
        smartBlend = 0;
        downloadBlend = 0;
      } else if (pose.activeSlotSec === 0) {
        stageExit = 0;
        genieBlend = heroManualGenie;
        smartBlend = 0;
        downloadBlend = 0;
      } else if (pose.activeSlotSec === 1) {
        stageExit = 0;
        genieBlend = 1;
        smartBlend = 0;
        downloadBlend = 0;
      } else if (pose.activeSlotSec === 2) {
        stageExit = 0;
        genieBlend = 0;
        smartBlend = 1;
        downloadBlend = 0;
      } else if (pose.activeSlotSec === 5) {
        stageExit = 1;
        genieBlend = 0;
        smartBlend = 0;
        downloadBlend = 1;
      }
    }

    this.worldRoot.rotation.y = this.cur.pointerX * 0.042 + this.cur.stageDragY;
    this.worldRoot.rotation.x = this.cur.pointerY * 0.020 + this.cur.stageDragX;

    if (this.stageGroup) {
      this.stageGroup.visible = stageExit < 0.99;
      this.stageGroup.position.y = -stageExit * 5.2;

      if (this.winPrimary) {
        const useGenieNow = genieBlend > 0.48 && this.genieGroup !== null;
        const closedDrop = smartBlend * this.cur.smartClosed;
        const winScale = Math.max(0.001, (1 - closedDrop * 0.92) * (0.94 + 0.06 * introEase));
        this.winPrimary.visible = !useGenieNow && closedDrop < 0.96 && stageExit < 0.95;

        const smartAppX = lerp(-0.62, 0.72, this.cur.smartIsExcluded);
        const targetWinX = lerp(0.15 + this.cur.focusShiftX * (1 - genieBlend), smartAppX, smartBlend);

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
          (1 - genieBlend);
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
        const hapticDip = Math.sin(this.cur.hapticPulse * Math.PI * 2) * this.cur.hapticPulse * 0.035;
        this.dockRoot.position.y = -1.30 - hapticDip;
      }

      this.dockIcons.forEach((icon, idx) => {
        const dist = this.hoveredIconIdx >= 0 ? Math.abs(idx - this.hoveredIconIdx) : 99;
        const targetScale = dist === 0 ? 1.16 : dist === 1 ? 1.06 : 1.0;
        const targetLift = dist === 0 ? 0.13 : dist === 1 ? 0.045 : 0.0;

        this.iconScales[idx] = track(this.iconScales[idx], targetScale, fastDamp);
        this.iconLiftY[idx] = track(this.iconLiftY[idx], targetLift, fastDamp);

        if (this.iconBounce[idx] > 0.002) {
          this.iconBounce[idx] *= Math.exp(-3.6 * dt);
          if (this.iconBounce[idx] < 0.003) this.iconBounce[idx] = 0;
          maxDelta = Math.max(maxDelta, this.iconBounce[idx]);
        }

        const bounceOffset = Math.sin(this.iconBounce[idx] * Math.PI) * 0.14;
        const captureDip =
          idx === 2
            ? Math.sin(clamp((this.cur.genie - 0.70) / 0.30, 0, 1) * Math.PI) * 0.08
            : 0;
        const baseY = (icon.userData.baseY as number) ?? 0.39;
        icon.position.y = baseY + this.iconLiftY[idx] + bounceOffset - captureDip;
        icon.scale.setScalar(this.iconScales[idx]);
      });

      this.dockDots.forEach((dot, idx) => {
        const dm = dot.material as THREE.MeshStandardMaterial;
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

        if (!active) {
          dm.color.setHex(isDark ? 0x27272a : 0xd4d4d8);
          dm.emissive.setHex(0x000000);
          dm.emissiveIntensity = 0;
          dot.scale.setScalar(0.58);
        } else if (highlight) {
          dm.color.setHex(0x22c55e);
          dm.emissive.setHex(0x22c55e);
          dm.emissiveIntensity = 1.15;
          dot.scale.setScalar(1.32);
        } else {
          dm.color.setHex(isDark ? 0xf4f4f5 : 0x18181b);
          dm.emissive.setHex(isDark ? 0xa1a1aa : 0x000000);
          dm.emissiveIntensity = isDark ? 0.35 : 0;
          dot.scale.setScalar(1.0);
        }
      });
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
        this.iconGroup.rotation.y =
          -0.34 + this.cur.pointerX * 0.20 + this.cur.dragRotY;
        this.iconGroup.rotation.x =
          0.08 + this.cur.pointerY * 0.10 + this.cur.dragRotX;
      }
    }

    const t0 = performance.now();
    this.renderer.render(this.scene, this.camera);
    const frameMs = performance.now() - t0;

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
      maxDelta > 0.00035 ||
      this.draggingMonolith ||
      this.draggingStage ||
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
    stageBridge.renderSync = null;
    document.body.style.cursor = '';
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    this.unsubscribeBridge?.();
    this.resizeObserver?.disconnect();
    this.resizeObserver = null;
    window.removeEventListener('resize', this.handleResize);
    window.removeEventListener('scroll', this.handleScrollWake);
    window.removeEventListener('touchmove', this.handleScrollWake);
    window.removeEventListener('wheel', this.handleScrollWake);
    window.removeEventListener('pointermove', this.handlePointerMove);
    window.removeEventListener('pointerdown', this.handlePointerDown);
    window.removeEventListener('pointerup', this.handlePointerUp);
    window.removeEventListener('click', this.handleStageClick);
    document.removeEventListener('visibilitychange', this.handleVisibility);

    this.scene?.traverse((obj) => {
      if (obj instanceof THREE.Mesh) {
        obj.geometry?.dispose();
        if (Array.isArray(obj.material)) {
          obj.material.forEach((m) => m.dispose());
        } else {
          obj.material?.dispose();
        }
      }
    });
    this.genieTexture?.dispose();
    this.envLightRT?.dispose();
    this.envDarkRT?.dispose();
    this.pmremGenerator?.dispose();
    this.dracoLoader?.dispose();
    this.renderer?.dispose();
    delete window.__DOCKFLOW_STAGE__;
  }
}
