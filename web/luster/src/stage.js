// What a badge is drawn in, whichever view shows it: the studio the engine
// lights every badge with, drawn by three.js. One WebGL context serves the
// page; each view's frame is drawn there and copied onto the view's own
// canvas, as a browser allows only a few contexts a page and loses the
// oldest past them.
import * as THREE from 'three';
import { LusterError, engineError } from './errors.js';
import init, * as engine from '../engine/luster_wasm.js';
import { ask, compile } from './engine.js';

let here;

/** The engine on this thread, for what a view asks of it as it draws: a few
 *  numbers, and a turn's coast every frame. Nothing here mints. */
function local() {
  return (here ??= compile()
    .then((module) => init({ module_or_path: module }))
    .then(() => engine)
    .catch((e) => {
      here = undefined;
      throw e;
    }));
}

/** Copies a colour out of the engine and lets go of its own. */
function rgba(made) {
  const out = { r: made.r, g: made.g, b: made.b, a: made.a };
  made.free();
  return out;
}

const linear = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));

/** Edge of the irradiance cube's faces: a diffuse surface's light changes
 *  slowly with its direction. */
const IRRADIANCE_SIZE = 16;

/** The engine's showcase panorama is stored at this radiance a byte. */
const SHOWCASE_RANGE = 14;

/** Panoramas kept once no view shows them, and how long one must have been
 *  shown to be kept, in milliseconds. */
const KEPT_ENVIRONMENTS = 4;
const KEEP_AFTER = 500;

/** Lightings read, kept by what was asked. */
const KEPT_LIGHTINGS = 32;

const ROLES = ['plated', 'goldBack', 'field', 'art', 'glaze'];

let shared;

/** The studio, set up once for the page; a failure is not kept. */
export function studio() {
  return (shared ??= Studio.make().catch((e) => {
    shared = undefined;
    throw e instanceof LusterError
      ? e
      : new LusterError('engineFailure', `the studio could not start: ${e?.message ?? e}`);
  }));
}

const VERTEX = /* glsl */ `
attribute vec4 tangent;
varying vec3 vWorldPosition;
varying vec3 vNormal;
varying vec4 vTangent;
varying vec2 vUv;

void main() {
  vec4 world = modelMatrix * vec4(position, 1.0);
  vWorldPosition = world.xyz;
  // The badge is only turned, never scaled.
  mat3 turn = mat3(modelMatrix);
  vNormal = turn * normal;
  vTangent = vec4(turn * tangent.xyz, tangent.w);
  vUv = uv;
  gl_Position = projectionMatrix * viewMatrix * world;
}
`;

// The badge lit by the studio's panorama alone, as the Flutter plugin's
// shader (flutter/luster/shaders/luster_badge.frag) lights it: the split-sum
// specular with multiple-scattering energy, the diffuse light, and the
// specular anti-aliasing of a normal-mapped surface. The diffuse light is the
// engine's own irradiance rather than spherical harmonics, and the
// prefiltered panorama three.js's, read as flutter_scene reads its own.
const FRAGMENT = /* glsl */ `
#include <common>
#include <cube_uv_reflection_fragment>

uniform sampler2D map;
uniform sampler2D normalMap;
uniform samplerCube irradiance;
uniform sampler2D envMap;
uniform sampler2D dfgLUT;
// Linear base colour, and alpha.
uniform vec4 baseColor;
uniform vec3 dielectricF0;
// Metallic, perceptual roughness, normal scale, whether there is a normal map.
uniform vec4 surface;
// Environment intensity, specular anti-aliasing variance and threshold.
uniform vec3 environment;
// Turns a direction in the scene into the one three.js's panorama is
// sampled by, and into the one the irradiance is: the lighting's rotation
// undone.
uniform mat3 panoramaAxes;
uniform mat3 irradianceAxes;

varying vec3 vWorldPosition;
varying vec3 vNormal;
varying vec4 vTangent;
varying vec2 vUv;

const float kMinRoughness = 0.045;

// flutter_scene prefilters its panorama at eight roughnesses, 0 to 1, and
// blends the two either side; a gloss between them takes some of the
// blurrier one, and RealityKit's reflections are softer still. Sampled the
// same way, a roughness 1.2 times the material's brings three.js's
// reflections to LusterShot's, the reverse's sandblast most of all.
const float kBands = 8.0;
const float kBlur = 1.2;

vec3 prefilteredRadiance(vec3 direction, float roughness) {
  float band = clamp(roughness * kBlur, 0.0, 1.0) * (kBands - 1.0);
  float below = floor(band);
  float above = min(below + 1.0, kBands - 1.0);
  return mix(
    textureCubeUV(envMap, direction, below / (kBands - 1.0)).rgb,
    textureCubeUV(envMap, direction, above / (kBands - 1.0)).rgb,
    band - below);
}

float antiAliasedRoughness(vec3 normal, float roughness) {
  vec3 dx = dFdx(normal);
  vec3 dy = dFdy(normal);
  float variance = environment.y * max(dot(dx, dx), dot(dy, dy));
  float kernel = min(2.0 * variance, environment.z);
  return sqrt(clamp(roughness * roughness + kernel, kMinRoughness * kMinRoughness, 1.0));
}

vec3 fresnelSchlickRoughness(float cosTheta, vec3 f0, float roughness) {
  return f0 + (max(vec3(1.0 - roughness), f0) - f0) * pow(clamp(1.0 - cosTheta, 0.0, 1.0), 5.0);
}

void main() {
  vec4 texel = texture2D(map, vUv);
  vec3 albedo = texel.rgb * baseColor.rgb;
  float alpha = texel.a * baseColor.a;

  vec3 geometric = normalize(vNormal);
  vec3 normal = geometric;
  if (surface.w > 0.5) {
    vec3 t = normalize(vTangent.xyz - geometric * dot(geometric, vTangent.xyz));
    vec3 b = cross(geometric, t) * vTangent.w;
    vec3 mapped = texture2D(normalMap, vUv).xyz * 2.0 - 1.0;
    mapped.xy *= surface.z;
    normal = normalize(mat3(t, b, geometric) * mapped);
  }
  float metallic = clamp(surface.x, 0.0, 1.0);
  float roughness = antiAliasedRoughness(normal, clamp(surface.y, kMinRoughness, 1.0));

  vec3 view = normalize(cameraPosition - vWorldPosition);
  vec3 reflectance = mix(dielectricF0, albedo, metallic);
  // The Fresnel and the split-sum energy take the geometric normal, the
  // reflection the perturbed one.
  float nDotV = max(dot(geometric, view), 0.0);
  vec3 reflected = reflect(-view, normal);
  vec3 kS = fresnelSchlickRoughness(nDotV, reflectance, roughness);

  vec3 diffuse = textureCube(irradiance, irradianceAxes * normal).rgb * environment.x;
  vec3 prefiltered = prefilteredRadiance(panoramaAxes * reflected, roughness) * environment.x;

  vec2 fab = texture2D(dfgLUT, vec2(roughness, nDotV)).rg;
  vec3 fssEss = kS * fab.x + fab.y;
  float ems = 1.0 - (fab.x + fab.y);
  vec3 fAvg = reflectance + (1.0 - reflectance) / 21.0;
  vec3 fmsEms = ems * fssEss * fAvg / (1.0 - fAvg * ems);
  vec3 kD = albedo * (1.0 - metallic) * (1.0 - fssEss + fmsEms);

  vec3 color = fssEss * prefiltered + (fmsEms + kD) * diffuse;
  gl_FragColor = vec4(color, 1.0) * alpha;
}
`;

// What a frame drawn in linear light shows once it is exposed, clamped and
// read through RealityKit's tone curve: what every platform shows.
const TONE_VERTEX = /* glsl */ `
varying vec2 vUv;
void main() {
  vUv = position.xy * 0.5 + 0.5;
  gl_Position = vec4(position.xy, 0.0, 1.0);
}
`;

const TONE_FRAGMENT = /* glsl */ `
uniform sampler2D frame;
uniform sampler3D tone;
// What of the frame's texture the view's frame takes up.
uniform vec2 extent;
uniform float exposure;
uniform float toneSize;
// How much of the colour is taken out of what is shown, 0 to 1.
uniform float grayscale;
varying vec2 vUv;

void main() {
  vec4 hdr = texture2D(frame, vUv * extent);
  vec3 color = hdr.a > 0.0 ? hdr.rgb / hdr.a : vec3(0.0);
  vec3 mapped = sRGBTransferOETF(vec4(clamp(color * exposure, 0.0, 1.0), 1.0)).rgb;
  vec3 shown = texture(tone, mapped * ((toneSize - 1.0) / toneSize) + 0.5 / toneSize).rgb;
  shown = mix(shown, vec3(dot(shown, vec3(0.2126, 0.7152, 0.0722))), grayscale);
  gl_FragColor = vec4(shown * hdr.a, hdr.a);
}
`;

/** The engine's panorama is laid out by longitude atan2(x, -z) in its
 *  right-handed space, three.js's by atan2(z, x): a quarter turn about y. */
const PANORAMA_AXES = new THREE.Matrix3().set(0, 0, -1, 0, 1, 0, 1, 0, 0);

class Studio {
  static async make() {
    const [here, images] = await Promise.all([local(), ask('studio', { irradianceSize: IRRADIANCE_SIZE })]);
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 1;
    const renderer = new THREE.WebGLRenderer({
      canvas,
      alpha: true,
      premultipliedAlpha: true,
      antialias: false,
      depth: false,
      powerPreference: 'high-performance',
    });
    try {
      // The frame is drawn in floating point, multisampled.
      if (!renderer.extensions.has('EXT_color_buffer_float') && !renderer.extensions.has('EXT_color_buffer_half_float')) {
        throw new Error('this browser cannot draw into floating-point buffers');
      }
      return new Studio(here, images, renderer);
    } catch (e) {
      // A failed studio leaves no context behind: the page has few.
      renderer.dispose();
      renderer.forceContextLoss();
      throw e;
    }
  }

  constructor(here, { showcase, sandblast }, renderer) {
    this.engine = here;
    this.renderer = renderer;
    this.canvas = renderer.domElement;
    renderer.setPixelRatio(1);
    renderer.setClearColor(0x000000, 0);
    renderer.toneMapping = THREE.NoToneMapping;

    const calibration = here.sceneCalibration();
    this.exposure = calibration.exposure;
    this.lampUnit = calibration.lampUnit;
    calibration.free();
    const camera = here.studioCamera();
    this.distance = camera.distance;
    camera.free();
    const handling = here.handling();
    this.handling = {
      spinPerPoint: handling.spinPerPoint,
      tiltPerPoint: handling.tiltPerPoint,
      tiltLimit: handling.tiltLimit,
      restingTilt: handling.restingTilt,
      restingSpin: handling.restingSpin,
      autoRotationSpeed: handling.autoRotationSpeed,
      entranceDuration: handling.entranceDuration,
    };
    handling.free();
    this.metals = { gold: rgba(here.defaultGold()), silver: rgba(here.silver()), copper: rgba(here.copper()) };

    this.grit = new THREE.DataTexture(sandblast.rgba, sandblast.width, sandblast.height);
    this.grit.wrapS = this.grit.wrapT = THREE.RepeatWrapping;
    this.grit.minFilter = THREE.LinearMipmapLinearFilter;
    this.grit.magFilter = THREE.LinearFilter;
    this.grit.generateMipmaps = true;
    this.grit.needsUpdate = true;
    this.white = new THREE.DataTexture(new Uint8Array([255, 255, 255, 255]), 1, 1);
    this.white.needsUpdate = true;

    const tone = here.realitykitTone();
    this.tone = toneTexture(tone);
    this.toneSize = tone.size;
    tone.free();

    // Drawn at the largest any view or still has asked for, grown and not
    // shrunk while views are left: a view smaller draws into a corner of it.
    this.frame = new THREE.WebGLRenderTarget(1, 1, {
      type: THREE.HalfFloatType,
      samples: 4,
      depthBuffer: true,
    });
    this.toneMaterial = new THREE.ShaderMaterial({
      vertexShader: TONE_VERTEX,
      fragmentShader: TONE_FRAGMENT,
      uniforms: {
        frame: { value: this.frame.texture },
        tone: { value: this.tone },
        extent: { value: new THREE.Vector2(1, 1) },
        exposure: { value: this.exposure },
        toneSize: { value: this.toneSize },
        grayscale: { value: 0 },
      },
      depthTest: false,
      depthWrite: false,
    });
    const triangle = new THREE.BufferGeometry();
    triangle.setAttribute('position', new THREE.Float32BufferAttribute([-1, -1, 0, 3, -1, 0, -1, 3, 0], 3));
    this.toneScene = new THREE.Scene();
    const toned = new THREE.Mesh(triangle, this.toneMaterial);
    toned.frustumCulled = false;
    this.toneScene.add(toned);
    this.toneCamera = new THREE.Camera();

    /** Panoramas by their key, prefiltered: those in use, the showcase's,
     *  and the last few shown. */
    this.environments = new Map();
    /** Those being painted, by their key. */
    this.painting = new Map();
    this.lightings = new Map();
    this.badges = new Map();
    this.keep(showcase).permanent = true;

    // A lost context takes every texture and target with it; three.js makes
    // them again when they are next used, but the prefiltered panorama is
    // drawn, not uploaded, and is drawn again.
    this.lost = false;
    this.canvas.addEventListener('webglcontextlost', (e) => {
      e.preventDefault();
      this.lost = true;
    });
    this.canvas.addEventListener('webglcontextrestored', () => {
      this.lost = false;
      for (const entry of this.environments.values()) this.prefilter(entry);
      for (const view of this.views) view.restored();
    });
    /** Every stage drawing here, told when the context comes back. */
    this.views = new Set();
  }

  /** A painted panorama on the GPU, prefiltered as three.js samples it. */
  keep({ key, range, panorama, irradiance }) {
    const entry = { key, range, panorama: equirectangular(panorama), irradiance: cube(irradiance), users: 0, permanent: false };
    this.prefilter(entry);
    this.environments.set(key, entry);
    return entry;
  }

  prefilter(entry) {
    const pmrem = new THREE.PMREMGenerator(this.renderer);
    entry.target?.dispose();
    entry.target = pmrem.fromEquirectangular(entry.panorama);
    pmrem.dispose();
    const height = entry.target.texture.image.height;
    const maxMip = Math.log2(height) - 2;
    entry.cubeUV = {
      ENVMAP_TYPE_CUBE_UV: '',
      CUBEUV_TEXEL_WIDTH: 1 / (3 * Math.max(Math.pow(2, maxMip), 7 * 16)),
      CUBEUV_TEXEL_HEIGHT: 1 / height,
      CUBEUV_MAX_MIP: `${maxMip}.0`,
    };
  }

  /**
   * A lighting as the studio builds it: `source` `showcase`, `off`, or a
   * lighting's JSON, `exposure` EV brighter and turned `rotation` radians
   * more. Throws a `LusterError` of kind `invalidLighting`.
   */
  lighting(source, exposure = 0, rotation = 0) {
    const asked = `${exposure} ${rotation} ${source}`;
    let lighting = this.lightings.get(asked);
    if (lighting) return lighting;
    const engine = this.engine;
    let read;
    try {
      read = source === 'showcase' ? engine.StudioLighting.showcase() : source === 'off' ? engine.StudioLighting.off() : new engine.StudioLighting(source);
    } catch (e) {
      throw new LusterError('invalidLighting', e?.message ?? String(e));
    }
    const studio = read.adjusted(exposure, rotation);
    read.free();
    try {
      const preset = studio.preset(SHOWCASE_RANGE);
      const finishes = {};
      for (const role of ROLES) {
        const f = studio.finish(role);
        finishes[role] = { metallic: f.metallic, roughness: f.roughness, specular: f.specular, plated: f.plated };
        f.free();
      }
      const lamps = studio.lamps(1).map((l) => {
        const out = {
          kind: l.kind,
          color: l.color,
          intensity: l.intensity,
          position: l.position,
          direction: l.direction,
          outer: l.outer,
          inner: l.inner,
        };
        l.free();
        return out;
      });
      lighting = {
        json: studio.toJson(),
        key: studio.environmentKey,
        rotation: studio.rotation,
        sceneLux: preset.sceneLux,
        finishes,
        lamps,
        environments: new Map(),
      };
      preset.free();
    } finally {
      studio.free();
    }
    // A slider leaves a trail of them: the oldest go.
    if (this.lightings.size >= KEPT_LIGHTINGS) this.lightings.delete(this.lightings.keys().next().value);
    this.lightings.set(asked, lighting);
    return lighting;
  }

  /** How much of its panorama `lighting` lights a badge with, the panorama
   *  stored at `range`. */
  environmentOf(lighting, range) {
    let worth = lighting.environments.get(range);
    if (worth === undefined) {
      const studio = new this.engine.StudioLighting(lighting.json);
      const preset = studio.preset(range);
      worth = preset.environment;
      preset.free();
      studio.free();
      lighting.environments.set(range, worth);
    }
    return worth;
  }

  /** `lighting`'s panorama claimed, if it is kept; null if it has none,
   *  undefined if it is still to be painted. */
  claim(lighting) {
    if (!lighting.key) return null;
    const entry = this.environments.get(lighting.key);
    if (!entry) return undefined;
    this.environments.delete(entry.key);
    this.environments.set(entry.key, entry);
    entry.users++;
    return entry;
  }

  /** `lighting`'s panorama, claimed by the caller, who lets go of it with
   *  `leave`; painted in the helper if it is not kept. */
  async environment(lighting) {
    const key = lighting.key;
    let entry = this.environments.get(key);
    if (!entry) {
      let painting = this.painting.get(key);
      if (!painting) {
        painting = ask('environment', { lighting: lighting.json, irradianceSize: IRRADIANCE_SIZE })
          .then((painted) => this.environments.get(key) ?? this.keep(painted))
          .finally(() => this.painting.delete(key));
        this.painting.set(key, painting);
      }
      entry = await painting;
    }
    this.environments.delete(key);
    this.environments.set(key, entry);
    entry.users++;
    return entry;
  }

  /** Lets go of a panorama claimed with `environment`, shown for `shown`
   *  milliseconds. One shown only a moment, passed through on a slider, is
   *  not kept for later. */
  leave(entry, shown) {
    if (--entry.users > 0 || entry.permanent) return;
    entry.kept ||= shown >= KEEP_AFTER;
    // Another claim may be on its way for the same panorama.
    setTimeout(() => {
      if (entry.users > 0 || !this.environments.has(entry.key)) return;
      if (!entry.kept) {
        this.forget(entry);
        return;
      }
      const idle = [...this.environments.values()].filter((e) => e.users === 0 && !e.permanent);
      for (const old of idle.slice(0, Math.max(0, idle.length - KEPT_ENVIRONMENTS))) this.forget(old);
    }, 0);
  }

  forget(entry) {
    this.environments.delete(entry.key);
    entry.target.dispose();
    entry.panorama.dispose();
    entry.irradiance.dispose();
  }

  /** The badge's meshes and textures on the GPU, shared by every view
   *  showing it until the last lets go. Each view is given a badge of its
   *  own, but those of one mint share their meshes, and are known by them. */
  hold(badge) {
    let held = this.badges.get(badge.submeshes);
    if (!held) {
      held = { users: 0, geometries: badge.submeshes.map(geometry), sheets: badge.textures.map(sheet) };
      this.badges.set(badge.submeshes, held);
    }
    held.users++;
    return held;
  }

  release(badge) {
    const held = this.badges.get(badge.submeshes);
    if (!held || --held.users > 0) return;
    this.badges.delete(badge.submeshes);
    for (const g of held.geometries) g.dispose();
    for (const s of held.sheets) s.dispose();
  }

  /** The materials for one of the badge's, plated in `metal` (sRGB) and
   *  lit by `lighting`, its panorama `entry`: what the panorama lights, and
   *  what the lamps do drawn over it. */
  materials(m, sheets, metal, lighting, entry) {
    const finish = lighting.finishes[m.role];
    const color = finish.plated ? metal : m.color;
    const base = new THREE.Color(linear(color.r), linear(color.g), linear(color.b));
    const map = m.texture !== undefined && m.texture < sheets.length ? sheets[m.texture] : null;
    const normalMap = m.role === 'goldBack' ? this.grit : null;
    // The lamps' light: three.js's own material, as flutter_scene's standard
    // one lights it. The badge's shader is the panorama's alone.
    const lamps =
      lighting.lamps.length > 0
        ? new THREE.MeshPhysicalMaterial({
            color: base,
            metalness: finish.metallic,
            roughness: finish.roughness,
            specularIntensity: finish.specular,
            map,
            normalMap,
          })
        : null;
    // Neither panorama nor lamp: a dark room, and a badge in it unlit.
    if (!entry) return { panorama: lamps ?? new THREE.MeshBasicMaterial({ color: 0x000000 }), lamps: null };
    if (lamps) {
      // Added to the panorama's light, before the frame is exposed.
      lamps.blending = THREE.CustomBlending;
      lamps.blendEquation = THREE.AddEquation;
      lamps.blendSrc = THREE.OneFactor;
      lamps.blendDst = THREE.OneFactor;
      lamps.blendSrcAlpha = THREE.ZeroFactor;
      lamps.blendDstAlpha = THREE.OneFactor;
      lamps.depthFunc = THREE.LessEqualDepth;
      lamps.depthWrite = false;
      // Placed as the panorama's shader places a vertex, so that this pass
      // meets the same depth everywhere rather than speckling where three.js's
      // own sum rounds the other way.
      lamps.onBeforeCompile = (shader) => {
        shader.vertexShader = shader.vertexShader.replace(
          '#include <project_vertex>',
          '#include <project_vertex>\ngl_Position = projectionMatrix * viewMatrix * (modelMatrix * vec4(transformed, 1.0));',
        );
      };
      lamps.customProgramCacheKey = () => 'luster-lamps-over-panorama';
    }
    const f0 = Math.min(Math.max(0.04 * finish.specular, 0), 1);
    const unturn = new THREE.Matrix3().setFromMatrix4(new THREE.Matrix4().makeRotationY(-lighting.rotation));
    const panorama = new THREE.ShaderMaterial({
      vertexShader: VERTEX,
      fragmentShader: FRAGMENT,
      defines: entry.cubeUV,
      uniforms: {
        map: { value: map ?? this.white },
        normalMap: { value: normalMap ?? this.white },
        irradiance: { value: entry.irradiance },
        envMap: { value: entry.target.texture },
        // three.js fills it in.
        dfgLUT: { value: null },
        baseColor: { value: new THREE.Vector4(base.r, base.g, base.b, 1) },
        dielectricF0: { value: new THREE.Vector3(f0, f0, f0) },
        surface: { value: new THREE.Vector4(finish.metallic, finish.roughness, 1, normalMap ? 1 : 0) },
        environment: { value: new THREE.Vector3(this.environmentOf(lighting, entry.range), 0.15, 0.2) },
        panoramaAxes: { value: PANORAMA_AXES.clone().multiply(unturn) },
        irradianceAxes: { value: unturn },
      },
    });
    return { panorama, lamps };
  }

  /** Gives back the frame's memory: no view is left to draw, or a still made
   *  it larger than they need. The next view to draw grows it again. */
  shrink() {
    this.frame.setSize(1, 1);
    this.renderer.setSize(1, 1, false);
  }

  /** The lamps `lighting` lights the studio with, in three.js's units,
   *  for a badge `size` across its longer side. */
  lampsFor(lighting, size) {
    const worth = lighting.sceneLux * this.lampUnit;
    return lighting.lamps.map((l) => {
      const color = new THREE.Color(l.color[0], l.color[1], l.color[2]);
      const [x, y, z] = l.position.map((v) => v * size);
      // A point's and a spot's intensity is what they give one unit away:
      // placed for a badge one unit across, they are as bright at its centre
      // at any size.
      const near = worth * l.intensity * size * size;
      let lamp;
      if (l.kind === 'point') {
        lamp = new THREE.PointLight(color, near, 0, 2);
        lamp.position.set(x, y, z);
      } else if (l.kind === 'spot') {
        lamp = new THREE.SpotLight(color, near, 0, l.outer, l.outer > 0 ? 1 - l.inner / l.outer : 0, 2);
        lamp.position.set(x, y, z);
        // Aimed down `direction`.
        const [dx, dy, dz] = l.direction;
        lamp.target.position.set(x + dx, y + dy, z + dz);
      } else {
        lamp = new THREE.DirectionalLight(color, worth * l.intensity);
        // Shining down `direction`: from the far side of the badge's centre.
        const [dx, dy, dz] = l.direction;
        lamp.position.set(-dx, -dy, -dz);
      }
      // The camera never turns: a lamp that follows it stands where it was
      // placed.
      return lamp;
    });
  }

  /**
   * Draws `scene` from `camera` into a `width` by `height` frame, `grayscale`
   * of its colour taken out, and copies it onto `context`, a 2D context of
   * that size.
   */
  draw(scene, camera, width, height, context, grayscale) {
    if (this.lost) return false;
    const renderer = this.renderer;
    const frame = this.frame;
    if (frame.width < width || frame.height < height) {
      frame.setSize(Math.max(frame.width, width), Math.max(frame.height, height));
    }
    if (this.canvas.width < width || this.canvas.height < height) {
      renderer.setSize(Math.max(this.canvas.width, width), Math.max(this.canvas.height, height), false);
    }
    frame.viewport.set(0, 0, width, height);
    frame.scissor.set(0, 0, width, height);
    frame.scissorTest = true;
    renderer.setRenderTarget(frame);
    renderer.clear();
    renderer.render(scene, camera);

    this.toneMaterial.uniforms.grayscale.value = grayscale;
    this.toneMaterial.uniforms.extent.value.set(width / frame.width, height / frame.height);
    renderer.setRenderTarget(null);
    renderer.setViewport(0, 0, width, height);
    renderer.setScissor(0, 0, width, height);
    renderer.setScissorTest(true);
    renderer.clear();
    renderer.render(this.toneScene, this.toneCamera);
    renderer.setScissorTest(false);

    // The frame is the canvas's bottom-left corner: WebGL's rows run up.
    context.clearRect(0, 0, width, height);
    context.drawImage(this.canvas, 0, this.canvas.height - height, width, height, 0, 0, width, height);
    return true;
  }
}

/** The engine's panorama, rows top to bottom, for three.js, which reads an
 *  equirectangular image with its first row at the bottom. */
function equirectangular({ width, height, rgba }) {
  const row = width * 4;
  const flipped = new Uint8Array(rgba.length);
  for (let y = 0; y < height; y++) {
    flipped.set(rgba.subarray(y * row, (y + 1) * row), (height - 1 - y) * row);
  }
  const texture = new THREE.DataTexture(flipped, width, height);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.mapping = THREE.EquirectangularReflectionMapping;
  // Longitude wraps; without it the seam behind shows as a line.
  texture.wrapS = THREE.RepeatWrapping;
  texture.magFilter = THREE.LinearFilter;
  texture.minFilter = THREE.LinearFilter;
  texture.needsUpdate = true;
  return texture;
}

/** Six faces stacked, +X to -Z, in WebGL's own orientation. */
function cube({ width, rgba }) {
  const face = width * width * 4;
  const faces = Array.from({ length: 6 }, (_, i) => {
    return new THREE.DataTexture(rgba.subarray(i * face, (i + 1) * face), width, width);
  });
  const texture = new THREE.CubeTexture(faces);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.magFilter = THREE.LinearFilter;
  texture.minFilter = THREE.LinearFilter;
  texture.generateMipmaps = false;
  texture.needsUpdate = true;
  return texture;
}

function toneTexture({ size, rgb }) {
  const data = new Uint8Array(size * size * size * 4);
  for (let i = 0, j = 0; i < rgb.length; i += 3, j += 4) {
    data[j] = rgb[i];
    data[j + 1] = rgb[i + 1];
    data[j + 2] = rgb[i + 2];
    data[j + 3] = 255;
  }
  const texture = new THREE.Data3DTexture(data, size, size, size);
  texture.magFilter = THREE.LinearFilter;
  texture.minFilter = THREE.LinearFilter;
  texture.unpackAlignment = 1;
  texture.needsUpdate = true;
  return texture;
}

function geometry(s) {
  const g = new THREE.BufferGeometry();
  const vertices = new THREE.InterleavedBuffer(s.vertices, 12);
  g.setAttribute('position', new THREE.InterleavedBufferAttribute(vertices, 3, 0));
  g.setAttribute('normal', new THREE.InterleavedBufferAttribute(vertices, 3, 3));
  g.setAttribute('uv', new THREE.InterleavedBufferAttribute(vertices, 2, 6));
  g.setAttribute('tangent', new THREE.InterleavedBufferAttribute(vertices, 4, 8));
  g.setIndex(new THREE.BufferAttribute(s.indices, 1));
  g.boundingBox = new THREE.Box3(new THREE.Vector3(...s.min), new THREE.Vector3(...s.max));
  g.boundingSphere = g.boundingBox.getBoundingSphere(new THREE.Sphere());
  return g;
}

/** A sheet with the mip chain the engine made for it, so that every
 *  renderer filters the same levels. */
function sheet({ width, height, levels }) {
  const mipmaps = levels.map((data, i) => ({
    data,
    width: Math.max(1, width >> i),
    height: Math.max(1, height >> i),
  }));
  const texture = new THREE.DataTexture(levels[0], width, height);
  texture.mipmaps = mipmaps;
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.minFilter = THREE.LinearMipmapLinearFilter;
  texture.magFilter = THREE.LinearFilter;
  texture.generateMipmaps = false;
  texture.needsUpdate = true;
  return texture;
}

/** One view's badge in the studio: its own scene and camera, drawn in the
 *  page's context. */
export class Stage {
  constructor(studio) {
    this.studio = studio;
    this.scene = new THREE.Scene();
    this.pivot = new THREE.Group();
    this.scene.add(this.pivot);
    // Its field of view is the engine's, set as it draws.
    this.camera = new THREE.PerspectiveCamera(1, 1, 0.1, 100);
    this.camera.position.set(0, 0, studio.distance);
    this.camera.lookAt(0, 0, 0);
    this.lamps = [];
    /** The panorama the materials reflect, since when, and what is wanted
     *  next: one is painted at a time, and only the latest asked for. */
    this.entry = null;
    this.shownAt = 0;
    this.wanted = null;
    this.waiting = null;
    this.disposed = false;
    this.badge = null;
    this.held = null;
    this.meshes = [];
    this.wide = 1;
    this.tall = 1;
    this.tilt = studio.handling.restingTilt;
    this.spin = studio.handling.restingSpin;
    this.flip = 0;
    /** How much of the colour is taken out of the picture, 0 to 1: read as
     *  it is drawn, and nothing is lit or plated again for it. */
    this.grayscale = 0;
    this.onRestored = null;
    studio.views.add(this);
  }

  /** Puts `badge` on stage, plated and lit as `appearance` says; null clears
   *  the stage. */
  show(badge, appearance) {
    if (badge === this.badge) return this.plate(appearance);
    // Held before the last is let go: another badge of the same mint keeps
    // its meshes on the GPU.
    const held = badge ? this.studio.hold(badge) : null;
    this.clear();
    if (!badge) return Promise.resolve();
    this.badge = badge;
    this.held = held;
    this.wide = 0;
    this.tall = 0;
    for (const [i, s] of badge.submeshes.entries()) {
      const mesh = new THREE.Mesh(this.held.geometries[i]);
      mesh.name = s.name;
      this.meshes.push(mesh);
      this.pivot.add(mesh);
      this.wide = Math.max(this.wide, Math.abs(s.min[0]) * 2, Math.abs(s.max[0]) * 2);
      this.tall = Math.max(this.tall, Math.abs(s.min[1]) * 2, Math.abs(s.max[1]) * 2);
    }
    this.appearance = null;
    const plated = this.plate(appearance);
    this.pose(this.tilt, this.spin, this.flip);
    return plated;
  }

  clear() {
    this.unlight();
    for (const mesh of this.meshes) {
      mesh.material?.dispose();
      mesh.userData.lamps?.material.dispose();
      this.pivot.remove(mesh);
    }
    this.meshes = [];
    if (this.badge) this.studio.release(this.badge);
    this.badge = null;
    this.held = null;
  }

  /**
   * Plates and lights the badge as `appearance` says: `metal` sRGB, and
   * `lighting` one the studio built. A lighting whose panorama is not yet
   * painted waits for it, the badge staying lit as it was; asked for
   * several meanwhile, only the last is painted. Resolves once the stage is
   * lit as asked, or as a later call asked.
   */
  plate(appearance) {
    this.wanted = appearance;
    if (this.waiting) return this.waiting;
    const entry = this.studio.claim(appearance.lighting);
    if (entry !== undefined) {
      this.apply(appearance, entry);
      return Promise.resolve();
    }
    return (this.waiting = this.light().finally(() => (this.waiting = null)));
  }

  async light() {
    for (;;) {
      const wanted = this.wanted;
      const lighting = wanted.lighting;
      let entry = null;
      if (lighting.key) {
        try {
          entry = await this.studio.environment(lighting);
        } catch (e) {
          if (wanted !== this.wanted) continue;
          // A badge put on stage since the last lighting is not left
          // unseen: it is lit by the showcase, which is always kept.
          if (!this.appearance) {
            const showcase = this.studio.lighting('showcase');
            this.apply({ ...wanted, lighting: showcase }, this.studio.claim(showcase));
          }
          throw engineError(e);
        }
        if (this.disposed || wanted !== this.wanted) {
          this.studio.leave(entry, 0);
          if (this.disposed) return;
          continue;
        }
      }
      this.apply(wanted, entry);
      if (wanted === this.wanted) return;
    }
  }

  apply(appearance, entry) {
    const same =
      this.appearance &&
      this.appearance.lighting === appearance.lighting &&
      sameColor(this.appearance.metal, appearance.metal) &&
      this.entry === entry;
    this.appearance = appearance;
    if (same) {
      if (entry) this.studio.leave(entry, 0);
      return;
    }
    if (this.entry) this.studio.leave(this.entry, performance.now() - this.shownAt);
    this.entry = entry;
    this.shownAt = performance.now();
    this.dress();
  }

  /** Builds the lamps and materials for the appearance and panorama. */
  dress() {
    const appearance = this.appearance;
    this.pivot.visible = true;
    for (const lamp of this.lamps) this.scene.remove(lamp, lamp.target);
    this.lamps = this.studio.lampsFor(appearance.lighting, Math.max(this.wide, this.tall, 1e-3));
    for (const lamp of this.lamps) {
      this.scene.add(lamp);
      // A spot aims at its target, which is placed in the scene.
      if (lamp.isSpotLight) this.scene.add(lamp.target);
    }
    if (!this.badge) return;
    for (const [i, s] of this.badge.submeshes.entries()) {
      const mesh = this.meshes[i];
      mesh.material?.dispose();
      mesh.userData.lamps?.material.dispose();
      if (mesh.userData.lamps) mesh.remove(mesh.userData.lamps);
      mesh.userData.lamps = null;
      const { panorama, lamps } = this.studio.materials(
        this.badge.materials[s.material],
        this.held.sheets,
        appearance.metal,
        appearance.lighting,
        this.entry,
      );
      mesh.material = panorama;
      if (lamps) {
        // The same surface again, its lamps' light added over the panorama's.
        const over = new THREE.Mesh(mesh.geometry, lamps);
        over.renderOrder = 1;
        mesh.add(over);
        mesh.userData.lamps = over;
      }
    }
  }

  /** Lets go of the panorama. */
  unlight() {
    if (this.entry) this.studio.leave(this.entry, performance.now() - this.shownAt);
    this.entry = null;
    this.appearance = null;
    // Not drawn unlit while a lighting is painted.
    this.pivot.visible = false;
  }

  /** Turns the badge to `tilt` (about x) and `spin` (about y), radians, then
   *  by `flip` about its own x: what is left of a flip entrance, so the badge
   *  turns over about its own axis however it is spun. */
  pose(tilt, spin, flip = 0) {
    this.tilt = tilt;
    this.spin = spin;
    this.flip = flip;
    this.pivot.quaternion
      .setFromAxisAngle(X, tilt)
      .multiply(new THREE.Quaternion().setFromAxisAngle(Y, spin))
      .multiply(new THREE.Quaternion().setFromAxisAngle(X, flip));
  }

  /** Draws the stage into `context`, `width` by `height` device pixels:
   *  `zoom` times closer than the badge fits, looking at `look`, a point of
   *  that fitting frame in fractions of it from its middle, down positive. */
  draw(context, width, height, zoom = 1, look = { x: 0, y: 0 }) {
    const aspect = width / Math.max(height, 1);
    this.camera.fov = this.studio.engine.fieldOfView(this.wide, this.tall, aspect);
    this.camera.aspect = aspect;
    // A part of that frame, seen from where the camera stands: the light and
    // its reflections stay as they are.
    if (zoom === 1) {
      this.camera.clearViewOffset();
    } else {
      const fullWidth = width * zoom;
      const fullHeight = height * zoom;
      const x = (fullWidth - width) / 2 + look.x * fullWidth;
      const y = (fullHeight - height) / 2 + look.y * fullHeight;
      this.camera.setViewOffset(fullWidth, fullHeight, x, y, width, height);
    }
    this.camera.updateProjectionMatrix();
    return this.studio.draw(this.scene, this.camera, width, height, context, this.grayscale);
  }

  /** The context came back: the materials take the panorama prefiltered
   *  again, and the view draws. */
  restored() {
    if (this.appearance) this.dress();
    this.onRestored?.();
  }

  dispose() {
    this.disposed = true;
    this.clear();
    for (const lamp of this.lamps) this.scene.remove(lamp, lamp.target);
    this.lamps = [];
    this.studio.views.delete(this);
    if (this.studio.views.size === 0) this.studio.shrink();
  }
}

const X = new THREE.Vector3(1, 0, 0);
const Y = new THREE.Vector3(0, 1, 0);

function sameColor(a, b) {
  return a.r === b.r && a.g === b.g && a.b === b.b && a.a === b.a;
}

/** A colour given as `#rrggbb` or `{ r, g, b }`, as sRGB from 0 to 1; null if
 *  it is neither. */
export function srgb(value) {
  if (value && typeof value === 'object') return { r: +value.r, g: +value.g, b: +value.b, a: 1 };
  const hex = typeof value === 'string' && /^#([0-9a-f]{6})$/i.exec(value.trim());
  if (!hex) return null;
  const n = parseInt(hex[1], 16);
  return { r: ((n >> 16) & 255) / 255, g: ((n >> 8) & 255) / 255, b: (n & 255) / 255, a: 1 };
}

/** A metal as sRGB from 0 to 1: one of the engine's by name, or a colour;
 *  its gold otherwise. */
export function metalColor(metal, metals) {
  if (typeof metal === 'string' && Object.hasOwn(metals, metal)) return metals[metal];
  return srgb(metal) ?? metals.gold;
}

/** How much of the colour to take out, within 0 to 1; none of it unless
 *  `value` is a number. */
export function grayscaleAmount(value) {
  return Math.min(Math.max(Number(value) || 0, 0), 1);
}

/** What a lighting is read from: `off`, a lighting's JSON, or the
 *  showcase whatever else is given. */
export function lightingSource(value) {
  if (value === 'off') return 'off';
  if (value && typeof value === 'object') return JSON.stringify(value);
  return 'showcase';
}
