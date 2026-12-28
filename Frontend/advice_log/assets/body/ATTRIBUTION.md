# Body map anatomy: attribution

The 3D anatomy of the body map (`muscles.bin`, `skeleton.bin`,
`organs.bin` in this folder) is made from BodyParts3D.

**BodyParts3D**, © The Database Center for Life Science, licensed under
Creative Commons Attribution 4.0 International (CC BY 4.0).

- Licence: https://dbarchive.biosciencedbc.jp/en/bodyparts3d/lic.html
- Licence terms: https://creativecommons.org/licenses/by/4.0/
- Dataset: https://dbarchive.biosciencedbc.jp/en/bodyparts3d/download.html
- Publication: Mitsuhashi et al. (2009), BodyParts3D: 3D structure database
  for anatomical concepts. https://doi.org/10.1093/nar/gkn613

It was taken from the packed BodyParts3D 4.0 data of **human-atlas**
(https://github.com/ashemag/human-atlas, commit
1c38bf35c254a891200d3cedecfd57abebe83d8d; app code © 2026 ashemag, MIT
licence), which converted the source to metres, Y up, and simplified it.
See `tool/body_model/upstream.json` for the pinned files and their hashes.

## Changes made here (as CC BY 4.0 asks us to say)

The meshes were **modified** by `tool/body_model/convert.py`:

- **Reshaped** to a neutral, androgynous build: a smooth width change by
  height (shoulders and upper chest a little narrower, hips and pelvis a
  little wider), applied to every layer alike; the pectoral, deltoid,
  upper trapezius, biceps and sternocleidomastoid muscles flattened a few
  millimetres; the larynx prominence and the brow ridge softened.
- **Left out**: the skin and hair, the teeth, the reproductive system and
  the external genitalia, and the structures that cannot be seen from
  outside.
- **Simplified** (quadric decimation) and cut into a whole-body mesh and
  finer close-up chunks per layer; vertex positions and normals quantised.
- A faint outline of the body and a see-through shell over the head and
  neck were made from the skin, smoothed and simplified; they are drawn
  but carry no anatomy.

BodyParts3D is an adult reference anatomy. It is not a complete model of
every structure or variation. The body map is for showing where something
is felt; it is not a clinical tool.
