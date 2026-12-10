# Unit economics: yerin.co (işletmelere online rezervasyon paneli, aylık abonelik)

Every number below comes from the input file. Nothing is looked up or guessed.

## One ücretli işletme / ay

| line | per ücretli işletme / ay |
| --- | ---: |
| Price | ₺799.00 |
| Ödeme altyapısı komisyonu (~%3 + sabit, varsayım) | -₺26.00 |
| Sunucu/veritabanı payı (Supabase, varsayım) | -₺15.00 |
| Destek ve kurulum zamanı karşılığı (varsayım) | -₺0.00 |
| **Contribution** (what each ücretli işletme / ay leaves to pay the fixed costs) | **₺758.00** (95%) |

## The margin that matters

Fixed costs: ₺2,900 a month (Reklam ve tanıtım (Instagram vb.) ₺1,500, Supabase Pro planı (~25 USD, varsayım) ₺1,100, Alan adı, araçlar, diğer ₺300, Kurucu maaşı (şimdilik 0, ödenmiyor) ₺0).

- **Break-even: 4 ücretli işletme (ay başına).** Below that you lose money every month.
- **Profit margin at your plan** (30 (ay)): **83%** of every sale, after every cost.
- Capacity: 300 (ay).

## Year 1, month by month

| month | ücretli işletme (ay başına) | revenue | profit | cumulative (after ₺4,500 startup) |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 0 | ₺0 | -₺2,900 | -₺7,400 |
| 2 | 0 | ₺0 | -₺2,900 | -₺10,300 |
| 3 | 0 | ₺0 | -₺2,900 | -₺13,200 |
| 4 | 4 | ₺3,196 | ₺132 | -₺13,068 |
| 5 | 7 | ₺5,593 | ₺2,406 | -₺10,662 |
| 6 | 10 | ₺7,990 | ₺4,680 | -₺5,982 |
| 7 | 13 | ₺10,387 | ₺6,954 | ₺972 |
| 8 | 16 | ₺12,784 | ₺9,228 | ₺10,200 |
| 9 | 19 | ₺15,181 | ₺11,502 | ₺21,702 |
| 10 | 22 | ₺17,578 | ₺13,776 | ₺35,478 |
| 11 | 26 | ₺20,774 | ₺16,808 | ₺52,286 |
| 12 | 30 | ₺23,970 | ₺19,840 | ₺72,126 |

- **Year 1 operating profit: ₺76,626** on ₺117,453 of revenue.
- After the ₺4,500 startup spend: ₺72,126.
- Startup money earned back: month 7.
- Cash you need before it pays for itself: **₺13,200**.

## What if

| scenario | margin at plan | break-even (ay) | year 1 profit |
| --- | ---: | ---: | ---: |
| Base plan | 83% | 4 | ₺76,626 |
| Price -10% | 81% | 5 | ₺64,881 |
| Volume -20% | 80% | 4 | ₺54,341 |
| Unit costs +15% | 82% | 4 | ₺75,722 |

No red flags in these numbers. They are only as good as the inputs: check every cost against a real quote.
