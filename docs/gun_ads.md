# AKM aim-down-sights

`scripts/gun_ads.gd` is attached to the Player as a child node and runs after
`Player._process`. Hold right mouse button (while the mouse is captured) to aim
down the AKM iron sights.

## Sight alignment

The ADS pose is derived from the AKM mesh's own iron sights (model space):

- rear sight notch: `(0, 0.136, -0.076)`
- front sight post top: `(0, 0.136, 0.310)`

The model is rotated 180° about Y (muzzle toward -Z), scaled 0.72 and offset by
`(-0.005, 0, -0.12)` inside `gun_root`, so both sights sit at gun_root-local
`(-0.005, 0.09792)` and the sight line is already parallel to -Z. In ADS the
hip-fire `rotation.y` of -1.5° is blended to 0 and `gun_root` is placed at
`(0.005, -0.09792, -0.18)` — i.e. `GUN_BASE + sight_offset` with
`sight_offset = (-0.235, 0.14208, 0.24)`. Both sights then project exactly onto
the camera's forward axis through screen centre (the crosshair), independent of
FOV and target distance. Camera FOV narrows 82° → 60° and spread is scaled to
55%. Recoil kick on `gun_root` (position/rotation.x) is kept and recovers to the
aligned pose.

## Bullet trajectory

`Player._try_fire()` casts a ray from the camera centre along the crosshair
(including the spread cone) to find the aim point. The bullet ray then starts
at the muzzle marker (`_muzzle_marker`, at the AKM muzzle brake, child of
`gun_root`) and travels toward that same aim point, eliminating camera/muzzle
parallax. Hits use the muzzle ray's hit position and direction.
