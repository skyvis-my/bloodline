# HTTP benchmark results

[Method and reproduction](README.md) · Medians of three trials. Higher req/s is better.

## Application

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 73,892 | 71,570–93,859 | 601 | 6050 | 22980 | 2.52 | 6.48 |
| Hello | before | 63,791 | 49,255–102,157 | 624 | 8680 | 48060 | 2.50 | 6.38 |
| Hello | plain | 98,403 | 59,544–114,811 | 547 | 1200 | 11410 | 2.25 | 6.42 |
| Hello | elysia | 75,043 | 68,218–79,067 | 661 | 4030 | 25310 | 65.19 | 69.43 |
| ID | bloodline | 82,074 | 64,781–84,588 | 656 | 2410 | 13370 | 2.53 | 6.48 |
| ID | before | 75,594 | 56,833–93,211 | 734 | 1320 | 7080 | 2.52 | 6.38 |
| ID | plain | 71,265 | 57,817–104,955 | 684 | 1410 | 8990 | 2.27 | 6.42 |
| ID | elysia | 74,191 | 63,086–107,687 | 643 | 3810 | 19840 | 68.08 | 69.43 |
| Create | bloodline | 73,564 | 58,501–101,192 | 636 | 5700 | 24300 | 2.61 | 6.48 |
| Create | before | 110,527 | 62,235–125,261 | 508 | 1060 | 8420 | 2.53 | 6.38 |
| Create | plain | 97,137 | 81,217–114,468 | 531 | 2410 | 17630 | 2.31 | 6.42 |
| Create | elysia | 56,165 | 49,244–91,166 | 826 | 5010 | 16750 | 75.39 | 69.43 |
| Order | bloodline | 78,599 | 74,735–90,170 | 553 | 6210 | 32560 | 2.55 | 6.48 |
| Order | before | 125,790 | 74,400–145,679 | 456 | 824 | 3580 | 2.48 | 6.38 |
| Order | plain | 124,610 | 100,348–166,672 | 462 | 761 | 5160 | 2.25 | 6.42 |
| Order | elysia | 76,795 | 50,068–131,478 | 622 | 3280 | 17760 | 72.44 | 69.43 |

12,728,830 measured requests, zero reported socket or HTTP errors.

- Hello, bloodline 1.158× vs before, 0.751× vs plain, 0.985× vs elysia
- ID, bloodline 1.086× vs before, 1.152× vs plain, 1.106× vs elysia
- Create, bloodline 0.666× vs before, 0.757× vs plain, 1.310× vs elysia
- Order, bloodline 0.625× vs before, 0.631× vs plain, 1.023× vs elysia

## Static routes

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| /hot | before-10 | 146,913 | 73,434–170,305 | 430 | 535 | 3640 | 2.47 | 5.79 |
| /hot | after-10 | 97,266 | 92,177–171,350 | 545 | 1930 | 19200 | 2.45 | 6.60 |
| /hot | before-100 | 73,964 | 49,323–160,680 | 607 | 5670 | 37350 | 2.78 | 6.34 |
| /hot | after-100 | 91,873 | 77,266–137,696 | 520 | 2490 | 17600 | 2.78 | 7.66 |
| /hot | before-1000 | 58,929 | 56,790–91,451 | 674 | 5900 | 21360 | 4.08 | 8.61 |
| /hot | after-1000 | 108,433 | 36,384–148,206 | 517 | 1060 | 11020 | 4.16 | 7.19 |
| /hot | before-10000 | 152,870 | 112,015–155,453 | 427 | 500 | 1010 | 20.41 | 11.31 |
| /hot | after-10000 | 93,481 | 31,523–116,263 | 539 | 2530 | 42010 | 21.42 | 12.78 |

7,695,568 measured requests, zero reported socket or HTTP errors.

- after-10 / before-10 0.662×
- after-100 / before-100 1.242×
- after-1000 / before-1000 1.840×
- after-10000 / before-10000 0.612×

## Instrumentation

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bare | 77,285 | 58,575–123,554 | 585 | 3950 | 17680 | 2.58 | 7.27 |
| Hello | metrics | 55,714 | 50,592–73,822 | 702 | 12880 | 37840 | 2.56 | 5.90 |
| Hello | tracing | 68,663 | 58,486–115,020 | 808 | 1370 | 12360 | 2.58 | 6.22 |

2,085,372 measured requests, zero reported socket or HTTP errors.

- Hello, bare 1.387× vs metrics, 1.126× vs tracing

## Earlier run during development

Shared machine load changed between and within rounds. These results show how much the comparison moved.

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 60,078 | 44,137–135,708 | 704 | 4330 | 35470 | 2.53 | 6.86 |
| Hello | before | 72,810 | 47,274–173,312 | 636 | 2840 | 19840 | 2.47 | 7.36 |
| Hello | plain | 162,226 | 43,916–185,912 | 364 | 578 | 2570 | 2.27 | 5.82 |
| Hello | elysia | 119,240 | 50,787–157,654 | 415 | 2120 | 26520 | 59.56 | 72.55 |
| ID | bloodline | 141,498 | 72,307–153,539 | 465 | 640 | 6930 | 2.55 | 6.86 |
| ID | before | 90,650 | 42,287–181,171 | 581 | 1190 | 6340 | 2.48 | 7.36 |
| ID | plain | 105,167 | 100,786–187,064 | 480 | 1210 | 6300 | 2.27 | 5.82 |
| ID | elysia | 80,128 | 60,577–161,338 | 623 | 2590 | 19330 | 69.41 | 72.55 |
| Create | bloodline | 131,978 | 87,077–171,330 | 443 | 769 | 2890 | 2.59 | 6.86 |
| Create | before | 140,481 | 58,048–162,070 | 406 | 870 | 6260 | 2.50 | 7.36 |
| Create | plain | 138,446 | 119,572–154,413 | 414 | 703 | 1890 | 2.25 | 5.82 |
| Create | elysia | 120,366 | 46,909–134,425 | 484 | 657 | 1410 | 75.73 | 72.55 |
| Order | bloodline | 121,977 | 118,348–134,089 | 464 | 1560 | 15780 | 2.53 | 6.86 |
| Order | before | 105,838 | 95,227–114,252 | 480 | 1580 | 13810 | 2.48 | 7.36 |
| Order | plain | 119,772 | 87,677–139,305 | 468 | 1010 | 10930 | 2.25 | 5.82 |
| Order | elysia | 105,619 | 81,032–133,081 | 479 | 1920 | 18730 | 73.31 | 72.55 |

16,757,666 measured requests, zero reported socket or HTTP errors.

- Hello, bloodline 0.825× vs before, 0.370× vs plain, 0.504× vs elysia
- ID, bloodline 1.561× vs before, 1.345× vs plain, 1.766× vs elysia
- Create, bloodline 0.939× vs before, 0.953× vs plain, 1.096× vs elysia
- Order, bloodline 1.152× vs before, 1.018× vs plain, 1.155× vs elysia

| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| /hot | before-10 | 151,140 | 131,964–184,441 | 417 | 547 | 1140 | 2.47 | 6.24 |
| /hot | after-10 | 146,528 | 107,295–181,609 | 424 | 568 | 1650 | 2.47 | 7.25 |
| /hot | before-100 | 171,160 | 95,697–186,184 | 398 | 485 | 592 | 2.78 | 4.38 |
| /hot | after-100 | 161,795 | 126,167–168,122 | 407 | 486 | 623 | 2.80 | 4.41 |
| /hot | before-1000 | 173,684 | 112,368–181,544 | 394 | 483 | 589 | 4.06 | 4.40 |
| /hot | after-1000 | 173,191 | 86,295–185,665 | 390 | 484 | 614 | 4.14 | 4.56 |
| /hot | before-10000 | 161,798 | 134,595–165,244 | 408 | 494 | 792 | 20.39 | 8.32 |
| /hot | after-10000 | 167,734 | 63,648–184,171 | 406 | 485 | 617 | 21.44 | 7.74 |

11,160,489 measured requests, zero reported socket or HTTP errors.

- after-10 / before-10 0.969×
- after-100 / before-100 0.945×
- after-1000 / before-1000 0.997×
- after-10000 / before-10000 1.037×

### Sensitivity of the comparison

| Bloodline / before | Earlier | Repeat |
|---|---:|---:|
| Hello | 0.825× | 1.158× |
| ID | 1.561× | 1.086× |
| Create | 0.939× | 0.666× |
| Order | 1.152× | 0.625× |
