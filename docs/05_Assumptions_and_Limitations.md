# Assumptions and Limitations

*ASPRS UNC Charlotte Student Chapter · ASPRS 2026 GeoChallenge*

## Assumptions

| # | Assumption | Why it matters | What happens if it is wrong |
| --- | --- | --- | --- |
| 1 | The pre-fire image shows the landscape before ignition, and the post-fire image after the fire stopped growing. | The method measures change between the two images. | Area burned after the post-fire image is missed (see the Table Rock trial in `04_Validation_Report.md`). |
| 2 | Most of the scene is unburned land. | Features are z-scores against the scene's typical change. | If the fire fills most of the scene, the typical change is itself burn, and the features shrink. Keep 5–10 km of unburned land around the fire. |
| 3 | The fire is the largest coherent change near the given fire point. | The fire is chosen as the burned group within 1 km of the point. | A wrong point, or another disturbance at the point (harvest, flooding, clear-cut), selects the wrong area. |
| 4 | Inputs are Sentinel-2 L2A surface reflectance, 7 bands in the order B2, B3, B4, B8, B8A, B11, B12, on one grid. | The model was trained on exactly these features. | The tool stops with a message for the wrong band count or mismatched grids. A different band order is not detected. |
| 5 | Reflectance is harmonised across processing baselines. | From January 2022, L2A digital numbers carry a +1000 offset. | The download tool removes it. For other sources, set `BOA_OFFSET` = 1000 for raw post-2022 L2A in 0–10,000. |
| 6 | Burning darkens SWIR-sensitive indices and reduces vegetation and moisture. | All 10 change indices rely on this. | Fires that leave little spectral change (light surface fires under a closed canopy, grass that regreens within weeks) are partly missed. |
| 7 | Water does not burn. | MNDWI > 0.3 on either date is excluded. | A marsh that is flooded on one date is excluded from the burn. |
| 8 | Cloud masking by the Sentinel-2 SCL layer is adequate. | Undetected cloud or smoke can look like change. | The median of several scenes suppresses most residual cloud; a single-scene composite does not. |

## Limitations

### Training data
- **Training fires.** 81 US wildfires from 14 fire-regime regions (2020–2025, 1,000–150,000 acres), from Alaska tundra to Florida marsh. Fires outside the US, very small fires and burns under snow are outside its experience.
- **Labels come from incident perimeters.** All land inside a WFIGS perimeter is labelled burned, including unburned islands. In 8 training fires the composites show no burn signal inside the perimeter (timing or imagery issues). Removing them changed nothing, so they were kept.
- **Hard negatives** were mined outside the training fires. Only the other fires in the 100-fire set were masked, so a few of them may be unmapped burns.
- **References:** the First Point reference is a slide outline (about 13 m georeferencing error), not an official perimeter; WFIGS perimeters are incident outlines that include unburned islands.

### Method
- **Resolution:** 20 m pixels. Features narrower than about 40 m (narrow unburned strips, roads) are not resolved, and the perimeter is stepped at pixel scale.
- **Minimum mapping units:** burned patches under 0.5 ha are removed; unburned islands under 2 ha are filled; patches up to 200 m apart are joined into one fire. Spot fires more than 200 m from the main fire are dropped unless they lie within 1 km of the fire point.
- **Low-severity edges** are the most common misses, as in the Pine Gulch hold-out (MTBS low severity detected at 55–75%).
- **Fire selection without a point** uses the largest burned group. Near agriculture this can be a harvested field; the tool warns.
- **The second opinion is a sanity check,** not a ground truth. On 21 unseen fires its warning (perimeter IoU below 0.5) flagged the two worst results and Phinney Lake (0.63), and once raised a false alarm (Courtrock, IoU 0.94). It missed Buckthorn (0.52), which the tool over-mapped 1.9×.
- **Known weak cases** on the validation fires: no burn visible in the composites (6_5, CA), over-mapping where much other change surrounds a small fire (Buckthorn, NM), and low-severity edges (Phinney Lake, UT; Station, NE).

### Data and software
- **Cloud cover** in the post-fire window can leave only one usable scene, or none. The tool widens empty windows twice by 30 days, which delays the post-fire image and allows more regrowth.
- **Shapefile geometry:** ENVI's raster-to-vector conversion can produce a ring that touches itself at a pixel corner (1 of 12 First Point polygons). Run Repair Geometry or make_valid before topology-sensitive analysis; the area does not change.
- **Platform:** Windows with ENVI 6.3 (6.2 expected to work). The download step needs internet access and Python 3 (installed packages are handled automatically). Installation into `Program Files` needs administrator rights.
- **Not real-time:** the earliest usable result follows the first clear Sentinel-2 image after containment, typically within 2–10 days.

## Recommended practice

1. Always give the fire location, and use the containment date as the fire end date.
2. Check `post_..._scenes.csv`: fewer than three post-fire scenes means a weak composite.
3. Read the warnings in `summary.txt`. A second-opinion IoU below 0.5 calls for a visual check.
4. When an official perimeter exists, add it as the reference to get `accuracy.txt`.
