#!/usr/bin/env python3
"""Builds the body map's 3D anatomy from the human-atlas data.

Source: https://github.com/ashemag/human-atlas (app code MIT; anatomy data
BodyParts3D 4.0, (c) The Database Center for Life Science, CC BY 4.0; see
assets/body/ATTRIBUTION.md). The meshes are modified here: reshaped to a
neutral, androgynous build, smoothed (Taubin smoothing, which keeps the
volume: muscles most, so they read as smooth idealised forms rather than a
segmented scan), simplified, and cut into chunks.

Usage (numpy, scipy and fast-simplification):

    python3 tool/body_model/convert.py /path/to/human-atlas

The checkout must be the commit pinned in upstream.json: the script runs
check_upstream.py --verify first, and every model file it reads must be
listed with its SHA-256 in upstream.json "files"; it stops otherwise.

Writes
  assets/body/muscles.bin, skeleton.bin, organs.bin
                                   one layer each (gzip, format below)
  lib/services/body_map/body_atlas.g.dart
                                   regions, their boxes, landmarks
  tool/body_model/landmarks.json   every bone and muscle: name, centroid,
                                   bounds (reference, not bundled)

What is left out of every layer: the skin and hair, the reproductive
system and the external genitalia; of the muscles, the thin sheets that
break into shards once simplified (THIN: the platysma, the inner
intercostals...). A layer keeps only the structures that can be seen from
outside (from 26 directions and from every close-up), simplified to about
60-80k triangles for the whole body, plus finer chunks for each close-up.

A close-up holds what lies in its regions' box, padded (PAD_REL, PAD_ABS):
a muscle or tendon at least WHOLE_IF inside is kept whole, one less inside
is left out (the whole body's mesh draws it), and bones are cut at the box.
A one-sided close-up ("knee/left") leaves out the other side's structures.
The app draws a muscle or tendon from the close-up or the whole body's mesh,
never both.

Tuning (environment): SMOOTH_MUSCLE, SMOOTH_TENDON, SMOOTH_BONE,
SMOOTH_ORGAN (rounds), PAD_REL, PAD_ABS, WHOLE_IF, THIN=1 (keep the thin
sheets), RESHAPE=0 (the source build), LAYERS, ONLY, OUT (write elsewhere,
for comparing), PW, PZ, MW, MZ (what counts as seen).

A layer, gzip of, little endian:
  'TTA1'
  uint16 P, then per structure: uint8 kind (colour), uint16 n + utf8 name,
         uint16 n + utf8 FMA concept id
  uint16 C, then per chunk:
    uint16 n + utf8 id ("" the whole body, "ghost" the faint outline,
           "shell" the see-through head and neck,
           "knee/left", "head"... a close-up), float32 box[6] (what the
           close-up covers: min x, y, z, max x, y, z),
    uint32 V, uint32 T, float32 min[3], float32 max[3],
    uint16 position[V*3] (0..65535 between min and max; metres, Y up,
           +X the person's left, +Z their front),
    int8 normal[V*3] (/127),
    uint8 region[V] (index into regions),
    uint16 triangle[T*3] (counter-clockwise seen from outside),
    uint16 structure[T]
"""

import gzip
import hashlib
import json
import os
import struct
import subprocess
import sys

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.abspath(os.path.join(HERE, '..', '..'))

REGIONS = [
    'head', 'neck', 'shoulder', 'upper_arm', 'elbow', 'forearm', 'wrist',
    'hand', 'chest', 'abdomen', 'upper_back', 'lower_back', 'hip', 'buttock',
    'groin', 'thigh', 'knee', 'lower_leg', 'ankle', 'foot',
]
R = {r: i for i, r in enumerate(REGIONS)}


HEAD_BONES = ['frontal bone', 'parietal bone', 'occipital bone',
              'temporal bone', 'sphenoid', 'ethmoid', 'nasal bone',
              'maxilla', 'zygomatic', 'mandible', 'vomer', 'palatine',
              'tooth', 'gingiva', 'alar cartilage']
NECK_BONES = ['atlas', 'axis', 'cervical vertebra', 'hyoid',
              'thyroid cartilage', 'cricoid']
CARPALS = ['capitate', 'hamate', 'lunate', 'pisiform', 'scaphoid',
           'trapezium', 'trapezoid', 'triquetral']
FOOT = ['calcaneus', 'cuboid', 'cuneiform bone', 'navicular', 'metatarsal',
        'toe', 'sesamoid', 'talus']


def bone_kind(name):
    n = name.lower()
    if 'intervertebral' in n:
        if 'cervical' in n or n.endswith('of axis'):
            return 'neck'
        return 'lumbar' if 'lumbar' in n else 'thoracic'
    if any(b in n for b in HEAD_BONES):
        return 'head'
    if any(b in n for b in NECK_BONES):
        return 'neck'
    for k in ['clavicle', 'scapula', 'humerus', 'radius', 'ulna', 'femur',
              'patella', 'tibia', 'fibula']:
        if n.endswith(k) or n == k:
            return k
    if 'hip bone' in n:
        return 'hip_bone'
    if any(c in n for c in CARPALS):
        return 'carpal'
    if 'metacarpal' in n or ('phalanx' in n and ('finger' in n or 'thumb' in n)):
        return 'hand'
    if any(f in n for f in FOOT):
        return 'foot'
    if 'sternum' in n or 'manubrium' in n or 'xiphoid' in n or 'costal cartilage' in n:
        return 'sternum'
    if n.endswith(' rib'):
        return 'rib'
    if 'thoracic vertebra' in n:
        return 'thoracic'
    if 'lumbar vertebra' in n:
        return 'lumbar'
    if n == 'sacrum' or 'coccyx' in n:
        return 'sacrum'
    return None


def verify(atlas_dir):
    """Stops unless [atlas_dir] is the pinned upstream commit."""
    pin = json.load(open(os.path.join(HERE, 'upstream.json')))
    code = subprocess.call([sys.executable, '-I',
                            os.path.join(HERE, 'check_upstream.py'),
                            '--verify', atlas_dir])
    if code != 0:
        sys.exit(f'{atlas_dir} does not match upstream.json (commit '
                 f'{pin["commit"]}): not converting.')
    return pin


# Muscles lie between the bones and the skin: they say better than a deep
# bone which part a bit of skin belongs to (the side of the thigh is not
# the fingertips beside it).
MUSCLE_KINDS = [
    ('humerus', ['deltoid', 'biceps brachii', 'triceps brachii', 'brachialis',
                 'coracobrachialis']),
    # Only muscle bellies: the long tendons run on into the hand and foot.
    ('radius', ['brachioradialis', 'flexor carpi', 'extensor carpi',
                'pronator teres', 'supinator', 'anconeus']),
    ('hand', ['of left hand', 'of right hand', 'abductor pollicis brevis',
              'opponens pollicis', 'flexor pollicis brevis',
              'adductor pollicis', 'lumbricals of']),
    ('sternum', ['pectoralis', 'serratus anterior', 'subclavius']),
    ('thoracic', ['trapezius', 'rhomboid', 'latissimus', 'iliocostalis',
                  'longissimus thoracis', 'spinalis', 'infraspinatus',
                  'supraspinatus', 'teres', 'levator scapulae']),
    ('lumbar', ['rectus abdominis', 'external oblique', 'internal oblique',
                'quadratus lumborum']),
    ('hip_bone', ['gluteus', 'piriformis']),
    ('femur', ['tensor fasciae latae', 'sartorius', 'rectus femoris',
               'vastus', 'adductor longus', 'adductor magnus',
               'adductor brevis', 'gracilis', 'biceps femoris',
               'semitendinosus', 'semimembranosus', 'iliotibial tract',
               'pectineus']),
    ('tibia', ['gastrocnemius', 'soleus', 'tibialis anterior',
               'popliteus', 'plantaris']),
    ('foot', ['of left foot', 'of right foot', 'hallucis brevis',
              'flexor digitorum brevis', 'abductor hallucis',
              'extensor digitorum brevis']),
    ('neck', ['sternocleidomastoid', 'platysma', 'scalenus', 'omohyoid',
              'sternohyoid', 'splenius']),
    ('head', ['temporalis', 'masseter', 'occipitofrontalis', 'orbicularis']),
]


def muscle_kind(name):
    n = name.lower()
    for kind, pats in MUSCLE_KINDS:
        if any(p in n for p in pats):
            return kind
    return None




# ---------------------------------------------------------------------------
# A neutral build: the source is an adult male reference. A smooth,
# height-dependent width warp (narrower shoulders, wider hips), applied to
# every layer alike so bones, muscles and organs stay together; the most
# male-coded muscles flattened a little; the larynx and the brow softened.

# Width factor by height (metres): shoulders and upper chest narrower,
# the waist as it is, hips and pelvis wider.
WIDTH = PchipInterpolator(
    [0.0, 0.62, 0.80, 0.90, 0.98, 1.08, 1.18, 1.30, 1.42, 1.50, 1.58, 2.0],
    [1.0, 1.0, 1.05, 1.065, 1.04, 1.0, 0.985, 0.945, 0.935, 0.97, 1.0, 1.0])
# Half the width of the trunk by height: past it (the arms) the warp moves
# things along with the edge of the trunk instead of stretching them.
HALF = PchipInterpolator([0.0, 0.8, 1.0, 1.3, 1.5, 2.0],
                         [0.15, 0.17, 0.15, 0.19, 0.12, 0.10])

# Muscles flattened along their own outward normals (metres at most).
FLATTEN = [
    ('pectoralis major', 0.005),
    ('deltoid', 0.003),
    ('descending part of', 0.003),  # upper trapezius
    ('biceps brachii', 0.003),
    ('sternocleidomastoid', 0.002),
]


def warp(p):
    x, y = p[:, 0], p[:, 1]
    w = HALF(y)
    out = p.copy()
    out[:, 0] = x + (WIDTH(y) - 1) * w * np.tanh(x / w)
    return out


def reshape(name, pos, nrm, eye_y):
    """The part [name] after the warp and the softening."""
    n = name.lower()
    if os.environ.get('RESHAPE') == '0':
        # For comparing: the source build, unchanged.
        return pos
    pos = warp(pos)
    for pat, depth in FLATTEN:
        if pat in n and ('trapezius' in n or pat != 'descending part of'):
            c = pos.mean(0)
            out = pos - c
            out[:, 1] = 0
            out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-9)
            # Only the outer surface moves; the side against the bone stays.
            k = np.clip((nrm * out).sum(1), 0, 1)
            pos = pos - nrm * (depth * k)[:, None]
    if n == 'thyroid cartilage':
        # The larynx prominence: its front pulled back.
        z0 = np.percentile(pos[:, 2], 40)
        f = np.clip((pos[:, 2] - z0) / 0.02, 0, 1)
        pos[:, 2] -= f * f * 0.006
    if n == 'frontal bone':
        # The brow ridge: the front of the bone just above the eyes.
        y0 = eye_y + 0.022
        f = np.exp(-((pos[:, 1] - y0) / 0.012) ** 2) * np.clip(nrm[:, 2], 0, 1)
        pos[:, 2] -= f * 0.0025
    return pos


# ---------------------------------------------------------------------------
# What goes in each layer.

LEAVE_OUT = ['penis', 'testi', 'scrot', 'epididym', 'prostate', 'seminal',
             'deferent', 'spermatic', 'ischiocavernosus', 'bulbospongiosus',
             'perineal', 'urethra', 'pubic hair']
EYES = ['sclera', 'iris', 'lens', 'external ear']
# Thin sheets and deep slips that break into shards once simplified, and
# that an anatomy illustration leaves out too: the surface muscles read
# cleanly without them.
THIN = ['platysma', 'internal intercostal', 'innermost intercostal',
        'levatores costarum', 'subcostal',
        'transversus thoracis', 'serratus posterior']
BRAIN_CAVITIES = ['third ventricle', 'fourth ventricle', 'interventricular',
                  'lateral ventricle']


def in_layer(layer, p):
    n = p['name'].lower()
    s = p['system']
    if s in ('reproductive', 'integumentary') or any(w in n for w in LEAVE_OUT):
        return False
    if kind_of(p) == K['tooth'] or 'gingiva' in n:
        # No teeth anywhere: the head stays calm.
        return False
    if layer == 'muscles':
        if os.environ.get('THIN') != '1' and any(w in n for w in THIN):
            return False
        return s in ('muscular', 'connective', 'skeletal') or (
            s == 'sensory' and any(w in n for w in EYES))
    if layer == 'skeleton':
        return s == 'skeletal' or (
            s == 'sensory' and any(w in n for w in EYES[:3]))
    if layer == 'organs':
        if any(w in n for w in BRAIN_CAVITIES):
            return False
        if s == 'endocrine':
            return 'adrenal' in n
        return s in ('digestive', 'respiratory', 'cardiac', 'urinary',
                     'lymphatic')
    return False


# Colours, by kind (BodyPalette in the app has one per kind).
KINDS = ['muscle', 'tendon', 'bone', 'tooth', 'cartilage', 'eye_white',
         'iris', 'pupil', 'liver', 'stomach', 'small_intestine',
         'large_intestine', 'lung', 'heart', 'kidney', 'bladder', 'spleen',
         'pancreas', 'gallbladder', 'airway', 'gland', 'organ', 'ghost',
         'ear']
K = {k: i for i, k in enumerate(KINDS)}


def kind_of(p):
    n = p['name'].lower()
    s = p['system']
    if s == 'sensory':
        if 'sclera' in n:
            return K['eye_white']
        if 'iris' in n:
            return K['iris']
        if 'lens' in n:
            return K['pupil']
        return K['ear']
    if s == 'connective' or 'tendon' in n or 'aponeurosis' in n or \
            'retinaculum' in n or 'tract' in n or 'linea alba' in n:
        return K['tendon']
    if s == 'muscular':
        return K['muscle']
    if s == 'skeletal':
        if 'tooth' in n or 'incisor' in n or 'molar' in n or 'canine' in n:
            return K['tooth']
        if 'cartilage' in n or 'disc' in n or 'meniscus' in n or \
                'gingiva' in n:
            return K['cartilage']
        return K['bone']
    for words, kind in (
            (['liver', 'hepatic', 'caudate lobe'], 'liver'),
            (['stomach', 'esophagus', 'duodenum'], 'stomach'),
            (['jejunum', 'ileum', 'mesentery'], 'small_intestine'),
            (['colon', 'rectum', 'appendix', 'cecal', 'taenia', 'mesocolon',
              'mesoappendix'], 'large_intestine'),
            (['bronch', 'lung', 'lobe of'], 'lung'),
            (['trachea', 'larynx', 'pharynx'], 'airway'),
            (['kidney', 'ureter', 'adrenal'], 'kidney'),
            (['bladder'], 'bladder'),
            (['spleen'], 'spleen'),
            (['pancrea'], 'pancreas'),
            (['gallbladder', 'cystic duct', 'bile'], 'gallbladder'),
            (['thymus', 'gland', 'tongue'], 'gland')):
        if any(w in n for w in words):
            return K[kind]
    if s == 'cardiac':
        return K['heart']
    if s == 'respiratory':
        return K['lung']
    return K['organ']


# ---------------------------------------------------------------------------
# Mesh helpers.

def neighbours(tris, n):
    """Who is next to whom on the mesh, and how many each has."""
    from scipy.sparse import coo_matrix
    i = np.concatenate([tris[:, 0], tris[:, 1], tris[:, 2],
                        tris[:, 1], tris[:, 2], tris[:, 0]])
    j = np.concatenate([tris[:, 1], tris[:, 2], tris[:, 0],
                        tris[:, 0], tris[:, 1], tris[:, 2]])
    m = coo_matrix((np.ones(len(i)), (i, j)), shape=(n, n)).tocsr()
    m.data[:] = 1
    deg = np.asarray(m.sum(1)).ravel()
    return m, np.maximum(deg, 1)


def face_normals(pos, tri):
    a, b, c = pos[tri[:, 0]], pos[tri[:, 1]], pos[tri[:, 2]]
    return np.cross(b - a, c - a)


def vertex_normals(pos, tri):
    fn = face_normals(pos, tri)
    vn = np.zeros_like(pos)
    for k in range(3):
        np.add.at(vn, tri[:, k], fn)
    return vn / np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-12)


def weld(pos, nrm, tri):
    """One vertex where the source has several at the same place."""
    key = np.round(pos * 1e5).astype(np.int64)
    _, first, inv = np.unique(key, axis=0, return_index=True,
                              return_inverse=True)
    inv = inv.ravel()
    tri = inv[tri]
    tri = tri[(tri[:, 0] != tri[:, 1]) & (tri[:, 1] != tri[:, 2]) &
              (tri[:, 0] != tri[:, 2])]
    return pos[first], nrm[first], tri


def taubin(pos, tri, iters, lam=0.5, mu=-0.53):
    """[pos] smoothed over the mesh without shrinking it: the bumps and
    ridges of a body scanned and segmented slice by slice taken out, the
    form kept."""
    if iters <= 0 or len(tri) == 0:
        return pos
    m, deg = neighbours(tri, len(pos))
    for _ in range(iters):
        for f in (lam, mu):
            pos = pos + f * ((m @ pos) / deg[:, None] - pos)
    return pos


# How many rounds of smoothing each kind of structure gets: muscles most,
# so they read as smooth idealised forms and not as a scan.
SMOOTH = {
    'muscle': int(os.environ.get('SMOOTH_MUSCLE', 20)),
    'tendon': int(os.environ.get('SMOOTH_TENDON', 10)),
    'bone': int(os.environ.get('SMOOTH_BONE', 4)),
    'organ': int(os.environ.get('SMOOTH_ORGAN', 4)),
}


def smoothed(p, mesh):
    pos, nrm, tri = mesh
    k = KINDS[kind_of(p)]
    rounds = SMOOTH['muscle'] if k == 'muscle' else \
        SMOOTH['tendon'] if k == 'tendon' else \
        SMOOTH['bone'] if k in ('bone', 'cartilage') else \
        SMOOTH['organ'] if k not in ('eye_white', 'iris', 'pupil', 'ear') \
        else 0
    if rounds == 0:
        return mesh
    return taubin(pos, tri, rounds), nrm, tri


def simplify(pos, tri, keep):
    """[pos], [tri] with about [keep] of the triangles (a fraction)."""
    import fast_simplification
    if keep >= 0.98 or len(tri) < 40:
        return pos, tri
    target = max(12, int(len(tri) * keep))
    p2, t2 = fast_simplification.simplify(
        pos.astype(np.float32), tri.astype(np.int32),
        target_count=target)
    if len(t2) == 0:
        return pos, tri
    return p2.astype(np.float64), t2.astype(np.int64)


def directions(n_around, tilts):
    out = []
    for t in tilts:
        for i in range(n_around):
            a = 2 * np.pi * i / n_around
            out.append([np.sin(a) * np.cos(t), np.sin(t), np.cos(a) * np.cos(t)])
    return np.array(out)


def whole_directions():
    d = set()
    for x in (-1, 0, 1):
        for y in (-1, 0, 1):
            for z in (-1, 0, 1):
                if (x, y, z) != (0, 0, 0):
                    d.add((x, y, z))
    d = np.array(sorted(d), float)
    return d / np.linalg.norm(d, axis=1, keepdims=True)


def seen(points, owner, n_parts, views, pix, count=None):
    """How many pixels each part owns at most, over [views]: a z-buffer of
    the points, the front-most one per pixel (counted only where [count]
    is true for that point)."""
    best = np.zeros(n_parts, np.int64)
    for d in views:
        w = d / np.linalg.norm(d)
        up = np.array([0.0, 1.0, 0.0])
        if abs(w @ up) > 0.95:
            up = np.array([0.0, 0.0, 1.0])
        u = np.cross(up, w)
        u /= np.linalg.norm(u)
        v = np.cross(w, u)
        i = np.floor(points @ u / pix).astype(np.int64)
        j = np.floor(points @ v / pix).astype(np.int64)
        key = (i - i.min()) * (j.max() - j.min() + 1) + (j - j.min())
        depth = points @ w
        order = np.lexsort((-depth, key))
        k = key[order]
        first = order[np.r_[True, k[1:] != k[:-1]]]
        if count is not None:
            first = first[count[first]]
        best = np.maximum(best, np.bincount(owner[first], minlength=n_parts))
    return best


ZONES = {
    'head': (['head'], False), 'neck': (['neck'], False),
    'shoulder': (['shoulder'], True),
    'arm': (['upper_arm', 'elbow', 'forearm'], True),
    'hand': (['wrist', 'hand'], True), 'chest': (['chest'], False),
    'abdomen': (['abdomen'], False), 'upper_back': (['upper_back'], False),
    'lower_back': (['lower_back'], False),
    'pelvis': (['hip', 'groin', 'buttock'], False),
    'thigh': (['thigh'], True), 'knee': (['knee'], True),
    'lower_leg': (['lower_leg'], True), 'foot': (['ankle', 'foot'], True),
}

PIX_WHOLE = float(os.environ.get('PW', 0.004))
PIX_ZONE = float(os.environ.get('PZ', 0.002))
MIN_WHOLE = int(os.environ.get('MW', 8))
MIN_ZONE = int(os.environ.get('MZ', 12))
# How far past its regions a close-up reaches (of its largest side, and
# metres), and how much of a structure inside it keeps the whole of it.
PAD_REL = float(os.environ.get('PAD_REL', 0.35))
PAD_ABS = float(os.environ.get('PAD_ABS', 0.03))
WHOLE_IF = float(os.environ.get('WHOLE_IF', 0.3))
LEG = ['thigh', 'knee', 'lower_leg', 'ankle', 'foot']
ARM = ['upper_arm', 'elbow', 'forearm', 'wrist', 'hand']
TARGET = {'muscles': 72000, 'skeleton': 60000, 'organs': 40000}
# Finer chunks for the close-ups that need them (the trunk and the long
# bones zoom less, and the whole-body mesh is fine there): how many times
# finer than the whole body.
DETAIL = {
    'muscles': {'head': 2.5, 'neck': 2.5, 'shoulder': 3.0, 'hand': 2.5,
                'knee': 3.0, 'lower_leg': 2.0, 'foot': 2.5},
    'skeleton': {'head': 2.0, 'hand': 2.0, 'knee': 3.0, 'foot': 2.0},
    'organs': {},
}


def zone_boxes(boxes):
    out = {}
    for zone, (regions, sided) in ZONES.items():
        for side in (('left', 'right') if sided else ('both',)):
            bs = [boxes[f'{r}/{side}'] for r in regions if f'{r}/{side}' in boxes]
            lo = np.min([b[:3] for b in bs], 0)
            hi = np.max([b[3:] for b in bs], 0)
            key = zone if not sided else f'{zone}/{side}'
            out[key] = (lo, hi)
    return out


def chunk_bytes(cid, box, pos, nrm, reg, tri, part):
    lo = pos.min(0)
    hi = pos.max(0)
    span = np.maximum(hi - lo, 1e-9)
    q = np.round((pos - lo) / span * 65535).astype('<u2')
    nq = np.clip(np.round(nrm * 127), -127, 127).astype(np.int8)
    assert len(pos) < 65536, (cid, len(pos))
    name = cid.encode()
    return b''.join([
        struct.pack('<H', len(name)), name,
        struct.pack('<6f', *box),
        struct.pack('<II', len(pos), len(tri)),
        struct.pack('<3f', *lo), struct.pack('<3f', *hi),
        q.tobytes(), nq.tobytes(), reg.astype(np.uint8).tobytes(),
        tri.astype('<u2').tobytes(), part.astype('<u2').tobytes(),
    ])


def merge(pieces):
    """One mesh from [(part, pos, tri)], sorted by part."""
    pos, nrm, tri, part = [], [], [], []
    base = 0
    for pi, p, t in pieces:
        used = np.unique(t)
        remap = np.full(len(p), -1)
        remap[used] = np.arange(len(used))
        pp = p[used]
        tt = remap[t]
        pos.append(pp)
        nrm.append(vertex_normals(pp, tt))
        tri.append(tt + base)
        part.append(np.full(len(tt), pi))
        base += len(pp)
    if not pos:
        return (np.zeros((0, 3)),) * 2 + (np.zeros((0, 3), int), np.zeros(0, int))
    return (np.concatenate(pos), np.concatenate(nrm), np.concatenate(tri),
            np.concatenate(part))


def main(atlas_dir):
    pin = verify(atlas_dir)
    atlas = json.load(open(os.path.join(atlas_dir, 'public/models/atlas.json')))
    by_name = {p['name']: p for p in atlas['parts']}
    chunks = {}

    def raw(p):
        if p['chunk'] not in chunks:
            rel = f'public/models/body-{p["chunk"]}.bin'
            data = open(os.path.join(atlas_dir, rel), 'rb').read()
            want = pin['files'].get(rel)
            got = hashlib.sha256(data).hexdigest()
            if want != got:
                sys.exit(f'{rel} is not pinned in upstream.json "files" '
                         f'(sha256 {got}): add it there after checking it '
                         f'comes from commit {pin["commit"]}.')
            chunks[p['chunk']] = data
        buf = chunks[p['chunk']]
        pos = np.frombuffer(buf, np.float32, p['vertexCount'] * 3,
                            p['positions']).reshape(-1, 3).astype(np.float64)
        nrm = np.frombuffer(buf, np.int16, p['vertexCount'] * 3,
                            p['normals']).reshape(-1, 3) / 32767.0
        idx = np.frombuffer(buf, np.uint32, p['indexCount'],
                            p['indices']).reshape(-1, 3).astype(np.int64)
        nrm = nrm / np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-9)
        return pos, nrm, idx

    eye_l = by_name['Anterior chamber of left eyeball']['bounds']
    eye_y = (eye_l[0][1] + eye_l[1][1]) / 2
    cache = {}

    def load(p):
        """A part reshaped, its triangles facing out."""
        if isinstance(p, str):
            p = by_name[p]
        if p['id'] in cache:
            return cache[p['id']]
        pos, nrm, idx = raw(p)
        # Counter-clockwise from outside, as the source normals say.
        fn = face_normals(pos, idx)
        agree = (fn * nrm[idx].sum(1)).sum(1)
        if (agree < 0).sum() > (agree > 0).sum():
            idx = idx[:, ::-1].copy()
        # Welded first: the source repeats a vertex where its normal
        # changes, and the reshape moves each copy along its own normal,
        # which would tear the surface apart along those seams. One vertex
        # per place, with the normal of the surface around it, moves as one.
        pos, nrm, idx = weld(pos, nrm, idx)
        nrm = vertex_normals(pos, idx)
        pos = reshape(p['name'], pos, nrm, eye_y)
        nrm = vertex_normals(pos, idx)
        cache[p['id']] = (pos, nrm, idx)
        return cache[p['id']]

    # The skin, never drawn, says which region each bit of the body is in
    # (the regions follow the surface: the side of the thigh, the back of
    # the knee), and gives the faint outline.
    pos, _, tris = load('Skin')
    parts = by_name
    # Bones: what each bit of skin lies over.
    bone_pts, bone_kinds, bone_names = [], [], []
    info = {}
    for name, p in parts.items():
        if p['system'] not in ('skeletal', 'muscular'):
            continue
        kind = muscle_kind(name) or (
            bone_kind(name) if p['system'] == 'skeletal' else None)
        if kind is None:
            continue
        bp, _, _ = load(p)
        step = max(1, len(bp) // 600)
        bone_pts.append(bp[::step])
        bone_kinds += [kind] * len(bp[::step])
        bone_names += [name] * len(bp[::step])
        if p['system'] == 'skeletal' and bone_kind(name) is not None:
            info[name] = (bp.min(0), bp.max(0), bp.mean(0))
    bone_pts = np.concatenate(bone_pts)
    tree = cKDTree(bone_pts)
    _, near = tree.query(pos)
    kind = np.array(bone_kinds)[near]
    bname = np.array(bone_names)[near]

    def b(name):
        return info[name]

    x, y, z = pos[:, 0], pos[:, 1], pos[:, 2]
    region = np.full(len(pos), R['abdomen'])
    side = np.where(x >= 0, 'Left', 'Right')
    xiphoid_y = b('Xiphoid process')[2][1]
    sacrum_top = b('Sacrum')[1][1]
    l_hip = b('Left hip bone')
    iliac_top = l_hip[1][1]
    for i in range(len(pos)):
        k = kind[i]
        s = side[i]
        if k == 'head':
            chin = b('Mandible')[0][1]
            region[i] = R['head'] if y[i] > chin - 0.01 or z[i] > 0.02 else R['neck']
        elif k == 'neck':
            region[i] = R['neck']
        elif k == 'clavicle':
            region[i] = R['shoulder'] if abs(x[i]) > 0.1 else R['chest']
        elif k == 'scapula':
            region[i] = R['shoulder'] if abs(x[i]) > 0.155 else R['upper_back']
        elif k == 'humerus':
            lo, hi, _ = b(f'{s} humerus')
            if y[i] > hi[1] - 0.07:
                region[i] = R['shoulder']
            elif y[i] < lo[1] + 0.05:
                region[i] = R['elbow']
            else:
                region[i] = R['upper_arm']
        elif k in ('radius', 'ulna'):
            lo, hi, _ = b(f'{s} radius')
            if y[i] > hi[1] - 0.035:
                region[i] = R['elbow']
            elif y[i] < lo[1] + 0.03:
                region[i] = R['wrist']
            else:
                region[i] = R['forearm']
        elif k == 'carpal':
            region[i] = R['wrist']
        elif k == 'hand':
            region[i] = R['hand']
        elif k == 'sternum':
            region[i] = R['chest'] if y[i] > xiphoid_y - 0.02 else R['abdomen']
        elif k in ('rib', 'thoracic'):
            if z[i] < -0.01:
                region[i] = R['upper_back'] if y[i] > xiphoid_y - 0.03 else R['lower_back']
            else:
                region[i] = R['chest'] if y[i] > xiphoid_y - 0.02 else R['abdomen']
        elif k in ('lumbar', 'sacrum'):
            region[i] = R['lower_back'] if z[i] < -0.02 else R['abdomen']
            if k == 'sacrum' and z[i] < -0.02 and y[i] < sacrum_top - 0.07:
                region[i] = R['buttock']
        elif k == 'hip_bone':
            if z[i] < -0.03:
                region[i] = R['lower_back'] if y[i] > iliac_top - 0.05 else R['buttock']
            elif abs(x[i]) > 0.13:
                region[i] = R['hip']
            elif y[i] > iliac_top - 0.06:
                region[i] = R['abdomen']
            else:
                region[i] = R['groin'] if abs(x[i]) < 0.11 else R['hip']
        elif k == 'femur':
            lo, hi, _ = b(f'{s} femur')
            pat_lo, pat_hi, _ = b(f'{s} patella')
            if y[i] > hi[1] - 0.1:
                if z[i] < -0.03:
                    region[i] = R['buttock']
                elif abs(x[i]) > 0.13:
                    region[i] = R['hip']
                else:
                    region[i] = R['groin'] if abs(x[i]) < 0.1 else R['thigh']
            elif y[i] < pat_hi[1] + 0.04:
                region[i] = R['knee']
            else:
                region[i] = R['thigh']
        elif k == 'patella':
            region[i] = R['knee']
        elif k in ('tibia', 'fibula'):
            lo, hi, _ = b(f'{s} tibia')
            if y[i] > hi[1] - 0.06:
                region[i] = R['knee']
            elif y[i] < lo[1] + 0.05:
                region[i] = R['ankle']
            else:
                region[i] = R['lower_leg']
        elif k == 'foot':
            n = bname[i].lower()
            region[i] = R['ankle'] if 'talus' in n and y[i] > 0.05 else R['foot']


    skin_pos = pos
    skin_tree = cKDTree(pos)
    boxes = {}
    for r, ri in R.items():
        for s, sel in (('left', x >= 0), ('right', x < 0), ('both', x == x)):
            m = (region == ri) & sel
            if m.sum() < 10:
                continue
            boxes[f'{r}/{s}'] = [*np.round(pos[m].min(0), 4),
                                 *np.round(pos[m].max(0), 4)]
    zboxes = zone_boxes(boxes)

    # The faint outline: the skin, much simpler, without the genitals.
    gp, gt = skin_pos, tris
    genital = np.zeros(len(gp), bool)
    for p in atlas['parts']:
        n = p['name'].lower()
        if p['system'] == 'reproductive' or any(w in n for w in LEAVE_OUT):
            rp = raw(p)[0] if os.environ.get('RESHAPE') == '0' else warp(raw(p)[0])
            d, _ = cKDTree(rp).query(gp)
            genital |= d < 0.012
    gt = gt[~genital[gt].any(1)]
    gp2, gt2 = simplify(gp, gt, 6000 / len(gt))
    ghost = (gp2, gt2)

    # A soft shell over the head and neck, drawn see-through over the skull
    # and eyes on every layer: the skin there, without hair, smoothed so
    # the face is only suggested, a little outside the skin.
    head = np.isin(region, [R['head'], R['neck']]) & (skin_pos[:, 1] > 1.40)
    st = tris[head[tris].all(1)]
    sp = skin_pos.copy()
    nbr = neighbours(st, len(sp))
    m, deg = nbr
    for _ in range(30):  # Taubin: smooth without shrinking
        for f in (0.5, -0.53):
            sp = sp + f * ((m @ sp) / deg[:, None] - sp)
    sp2, st2 = simplify(sp, st, 3000 / len(st))
    used = np.unique(st2)
    remap = np.full(len(sp2), -1)
    remap[used] = np.arange(len(used))
    sp2, st2 = sp2[used], remap[st2]
    sn2 = vertex_normals(sp2, st2)
    shell = (sp2 + sn2 * 0.002, st2)

    layer_sizes = {}
    out_dir = os.environ.get('OUT') or os.path.join(APP, 'assets/body')
    for layer in os.environ.get('LAYERS', 'muscles,skeleton,organs').split(','):
        members = [p for p in atlas['parts'] if in_layer(layer, p)]
        meshes = [smoothed(p, load(p)) for p in members]
        # What can be seen from outside.
        pts, owner = [], []
        for i, (pp, _, tt) in enumerate(meshes):
            pts += [pp, pp[tt].mean(1)]
            owner += [np.full(len(pp) + len(tt), i)]
        pts = np.concatenate(pts)
        owner = np.concatenate(owner)
        whole = seen(pts, owner, len(members), whole_directions(), PIX_WHOLE)
        vis = whole >= MIN_WHOLE
        print(f'  seen whole: {vis.sum()}')
        zone_views = directions(8, [0.0]) .tolist() + \
            directions(4, [0.5, -0.5]).tolist()
        # Close-ups: the whole body but the other arm or leg (the app
        # leaves it out too), counting what is seen of the close-up.
        _, near = skin_tree.query(pts)
        preg = region[near]
        zone_px = np.zeros(len(members), np.int64)
        legs = np.isin(preg, [R[r] for r in LEG])
        arms = np.isin(preg, [R[r] for r in ARM])
        for key, (lo, hi) in zboxes.items():
            pad = 0.03
            inside = np.all((pts >= lo - pad) & (pts <= hi + pad), 1)
            sel = np.ones(len(pts), bool)
            if '/' in key:
                side = key.split('/')[1]
                limb = legs if any(r in LEG for r in ZONES[key.split('/')[0]][0]) else arms
                other = pts[:, 0] < 0 if side == 'left' else pts[:, 0] >= 0
                sel = ~(limb & other)
            if not (inside & sel).any():
                continue
            zs = seen(pts[sel], owner[sel], len(members),
                      np.array(zone_views), PIX_ZONE, count=inside[sel])
            vis |= zs >= MIN_ZONE
            zone_px = np.maximum(zone_px, zs)
        print(f'  seen with close-ups: {vis.sum()}')
        keep = [i for i in range(len(members)) if vis[i]]
        # Triangles go where they are seen: each structure gets a share of
        # the budget by how much of it shows.
        area = np.maximum(whole * (PIX_WHOLE / PIX_ZONE) ** 2, zone_px)
        share = {i: float(area[i]) for i in keep}
        scale = TARGET[layer] / sum(share.values())
        total = sum(len(meshes[i][2]) for i in keep)
        print(f'{layer}: {len(keep)} of {len(members)} structures seen, '
              f'{total} triangles')
        if os.environ.get('ONLY'):
            continue
        names = [members[i] for i in keep]
        low = []
        for j, i in enumerate(keep):
            pp, _, tt = meshes[i]
            n = max(12.0, share[i] * scale)
            low.append((j, *simplify(pp, tt, n / len(tt))))
        finer = {}

        def high(j, factor):
            if (j, factor) not in finer:
                i = keep[j]
                pp, _, tt = meshes[i]
                n = max(12.0, share[i] * scale) * factor
                finer[(j, factor)] = simplify(pp, tt, n / len(tt))
            return finer[(j, factor)]

        def regions_of(p):
            _, near = skin_tree.query(p)
            return region[near]

        out = [struct.pack('<H', len(names))]
        for p in names:
            nm = p['name'].encode()
            cid = (p.get('conceptId') or '').encode()
            out += [struct.pack('<BH', kind_of(p), len(nm)), nm,
                    struct.pack('<H', len(cid)), cid]
        body = []
        bp, bn, bt, bpart = merge(low)
        body.append(chunk_bytes('', [0] * 6, bp, bn, regions_of(bp), bt, bpart))
        print(f'  whole body: {len(bp)} vertices, {len(bt)} triangles')
        for cid, (vp, vt) in (('ghost', ghost), ('shell', shell)):
            body.append(chunk_bytes(cid, [0] * 6, vp, vertex_normals(vp, vt),
                                    regions_of(vp), vt,
                                    np.full(len(vt), 0xFFFF)))
        detail_tris = 0
        for key, (lo, hi) in zboxes.items():
            factor = DETAIL[layer].get(key.split('/')[0])
            if factor is None:
                continue
            ext = (hi - lo).max()
            pad = PAD_REL * ext + PAD_ABS
            blo, bhi = lo - pad, hi + pad
            pieces = []
            side = key.split('/')[1] if '/' in key else None
            for j in range(len(keep)):
                bl, bh = meshes[keep[j]][0].min(0), meshes[keep[j]][0].max(0)
                if np.any(bh < blo) or np.any(bl > bhi):
                    continue
                # A one-sided close-up leaves the other side out: cut at
                # the box, its ribs and muscles would show as fragments
                # past the middle of the body.
                mx = meshes[keep[j]][0][:, 0].mean()
                if side and (mx < -0.01 if side == 'left' else mx > 0.01):
                    continue
                pp, tt = high(j, factor)
                c = pp[tt].mean(1)
                inside = np.all((c >= blo) & (c <= bhi), 1)
                if not inside.any():
                    continue
                # Cut at the box, a structure shows a ragged edge and the
                # hole behind it wherever the close-up looks past the box:
                # a muscle or tendon mostly inside is kept whole, and one
                # mostly outside is left to the whole body's mesh (the app
                # draws each muscle from one mesh or the other). Bones, the
                # ribs above all, are long and cut cleanly.
                if KINDS[kind_of(members[keep[j]])] in ('muscle', 'tendon'):
                    if inside.mean() < WHOLE_IF:
                        continue
                    inside[:] = True
                pieces.append((j, pp, tt[inside]))
            dp, dn, dt, dpart = merge(pieces)
            if len(dt) == 0:
                continue
            print(f'    {key}: {len(dp)} vertices, {len(dt)} triangles')
            detail_tris += len(dt)
            body.append(chunk_bytes(key, [*blo, *bhi], dp, dn, regions_of(dp),
                                    dt, dpart))
        print(f'  close-ups: {detail_tris} triangles')
        data = b'TTA1' + b''.join(out) + struct.pack('<H', len(body)) + \
            b''.join(body)
        path = os.path.join(out_dir, f'{layer}.bin')
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'wb') as f:
            f.write(gzip.compress(data, 9, mtime=0))
        layer_sizes[layer] = os.path.getsize(path)
        print(f'  {path}: {layer_sizes[layer]} bytes '
              f'({len(data)} before gzip)')
    print('all layers:', sum(layer_sizes.values()), 'bytes')
    if os.environ.get('OUT'):
        return

    def c(name):
        return [round(v, 4) for v in b(name)[2]]

    def centre(name):
        bb = load(name)[0]
        return [round(float(v), 4) for v in (bb.min(0) + bb.max(0)) / 2]

    marks = {
        'eye_left': centre('Anterior chamber of left eyeball'),
        'eye_right': centre('Anterior chamber of right eyeball'),
        'patella_left': c('Left patella'),
        'patella_right': c('Right patella'),
        'chin': [0, round(b('Mandible')[0][1], 4), 0],
        'head_top': [0, round(float(skin_pos[:, 1].max()), 4), 0],
        'xiphoid': c('Xiphoid process'),
        'navel': [0, round(b('Third lumbar vertebra')[2][1], 4), 0],
        'sacrum_top': [0, round(sacrum_top, 4), 0],
        'iliac_top': [0, round(iliac_top, 4), 0],
        'scapula_low': [0, round(b('Left scapula')[0][1], 4), 0],
        't7': c('Seventh thoracic vertebra'),
        'malleolus_medial': [0, round(b('Left tibia')[0][1], 4), 0],
        'malleolus_lateral': [0, round(b('Left fibula')[0][1], 4), 0],
        'elbow': [0, round(b('Left humerus')[0][1], 4), 0],
        'wrist': [0, round(b('Left radius')[0][1], 4), 0],
        'knuckles': [0, round(b('Left third metacarpal bone')[0][1], 4), 0],
        'ankle_front': [0, round(b('Left talus')[1][1], 4), 0],
        'heel_back': [0, 0, round(b('Left calcaneus')[0][2], 4)],
        'toes': [0, 0, round(b('Left first metatarsal bone')[1][2], 4)],
        'knee_joint_left': [0, round((b('Left femur')[0][1] + b('Left tibia')[1][1]) / 2, 4), 0],
        'knee_joint_right': [0, round((b('Right femur')[0][1] + b('Right tibia')[1][1]) / 2, 4), 0],
    }
    dart = os.path.join(APP, 'lib/services/body_map/body_atlas.g.dart')

    def lst(v):
        return '[' + ', '.join(f'{float(a)}' for a in v) + ']'

    with open(dart, 'w') as f:
        f.write('// Generated by tool/body_model/convert.py from BodyParts3D 4.0\n')
        f.write('// (CC BY 4.0, via human-atlas; reshaped). Do not edit.\n\n')
        f.write('/// The regions of the body, in the order of the layers\' files.\n')
        f.write('const List<String> bodyRegions = [\n')
        for r in REGIONS:
            f.write(f"  '{r}',\n")
        f.write('];\n\n')
        f.write('/// The colour kinds of the structures, in the files\' order.\n')
        f.write('const List<String> bodyKinds = [\n')
        for k in KINDS:
            f.write(f"  '{k}',\n")
        f.write('];\n\n')
        f.write('/// Each region\'s surface, "region/left|right|both": min x, y, z,\n')
        f.write('/// max x, y, z in metres (+x the left, +z the front).\n')
        f.write('const Map<String, List<double>> bodyRegionBoxes = {\n')
        for k, v in boxes.items():
            f.write(f"  '{k}': {lst(v)},\n")
        f.write('};\n\n')
        f.write('/// Landmarks the words for a place are measured from.\n')
        f.write('const Map<String, List<double>> bodyLandmarks = {\n')
        for k, v in marks.items():
            f.write(f"  '{k}': {lst(v)},\n")
        f.write('};\n')
    print('wrote', dart)

    ref = []
    for name, p in parts.items():
        if p['system'] not in ('skeletal', 'muscular'):
            continue
        lo_, hi_ = p['bounds']
        ref.append({
            'name': name,
            'concept': p.get('conceptId'),
            'system': p['system'],
            'centroid': [round((lo_[i] + hi_[i]) / 2, 4) for i in range(3)],
            'bounds': [[round(v, 4) for v in lo_], [round(v, 4) for v in hi_]],
        })
    json.dump(ref, open(os.path.join(HERE, 'landmarks.json'), 'w'), indent=0)
    print('landmarks.json', len(ref), '(source coordinates, before reshaping)')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else '/home/user/ashemag/human-atlas')
