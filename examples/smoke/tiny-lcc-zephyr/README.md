# tiny-lcc-zephyr

`tiny-lcc` with physics the zephyr engine supports, the set frothy's own
zephyr models run: WSM6 microphysics, Dudhia/RRTM radiation, MYNN boundary
layer and surface layer, Noah land surface, Grell-Freitas cumulus on d01.
The stock bundle's `physics_suite = 'CONUS'` is refused by zephyr, and the
lake model is off because the low-resolution static data can't feed it.
It is valid WRF too.

```
frothy run --bundle examples/smoke/tiny-lcc-zephyr --out ./out --engine zephyr
```
