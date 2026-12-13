# Beyond the Beat: Project Documentation

Understanding music through the MusicBrainz database

Technical and Scientific Programming, Deusto · December 2026

**Group 13:** Luka, David, Andrada, Antal

## Contents

1. [Introduction](#1-introduction)
2. [Dataset](#2-dataset)
3. [Data loading](#3-data-loading-01_loadr)
4. [Data quality audit and cleaning](#4-data-quality-audit-and-cleaning-02_auditr-03_cleanr)
5. [Integration and transformation](#5-integration-and-transformation-04_integrate_transformr)
6. [Exploratory analysis](#6-exploratory-analysis-05_explorer)
7. [Web application](#7-web-application-appr)
8. [Music recommender](#8-music-recommender-music-recommender)
9. [Deployment](#9-deployment-deploy)
10. [How to reproduce](#10-how-to-reproduce)
11. [Conclusions and limitations](#11-conclusions-and-limitations)

## 1. Introduction

This document is the technical report for our Technical and Scientific Programming project at Deusto. It describes the dataset we chose and why, and then goes through each stage of the work in the order we did it: loading, cleaning, integration, transformation, exploration and the web application. For each stage it explains which functions and parameters we used and why, what problems turned up in the data and how we handled them, and what each graph shows. Section 10 explains how to rebuild everything from the raw data.

The sections follow the data process, and each one names the R script it describes. Section 2 presents the dataset, sections 3 to 6 cover the pipeline scripts `01_load.R` to `05_explore.R`, and section 7 describes the web app with screenshots. Sections 8 and 9 cover two things we added beyond the brief: a music recommender and a Docker setup to put the app online. The last two sections explain how to reproduce the project and sum up the conclusions and limitations.

The project starts from the full MusicBrainz database, about 28 GB of raw text, and ends with ten findings about recorded music and a Shiny app to explore them. The questions fall into four groups:

- Over time: how releases, formats, genres and song length changed between 1878 and 2025.
- Geography: which genres, languages and record labels dominate in each country.
- Artists: how women are represented in band roles, and how career length relates to output.
- Discovery: given an artist, which similar artists a listener might like (the recommender).

The work is split into five R scripts that run in order, a Shiny app that reads their results, the recommender, and the deployment files.

| Deliverable | Files |
| --- | --- |
| Data pipeline | `01_load.R`, `02_audit.R`, `03_clean.R`, `04_integrate_transform.R`, `05_explore.R` |
| Web app | `app.R` |
| Recommender | `music-recommender/` |
| Deployment | `deploy/` |
| Figures and summaries | `output/figures/`, `data/analysis/` |

![Project pipeline: scripts, data files and outputs](pipeline.png)

Each script reads what the previous one wrote. The app only needs the small summaries to draw its charts; the database and the model are used only for recommendations.

## 2. Dataset

The data is the full MusicBrainz database export (mbdump) of 14 November 2026, schema sequence 31: 213 tables and about 28 GB of tab-separated text. MusicBrainz is an open, community-maintained encyclopedia of music, and its core data is released under the CC0 public-domain licence, so it can be used freely ([musicbrainz.org](https://musicbrainz.org/doc/MusicBrainz_Database)).

We load 48 of the 213 tables (about 20 GB), grouped into eight themes:

| Theme | What it holds | Main tables |
| --- | --- | --- |
| artists | Artists, their type, gender, area and country | `artist`, `area`, `gender`, `artist_type` |
| genres | Community tags and the curated genre list | `tag`, `genre`, `artist_tag`, `release_group_tag`, `recording_tag` |
| credits | Who is credited on an album or song | `artist_credit`, `artist_credit_name` |
| albums | Albums, their editions, dates, countries and formats | `release_group`, `release`, `release_country`, `medium` |
| members | Band membership and instruments | `l_artist_artist`, `link`, `instrument` |
| labels | Record labels and what they published | `label`, `release_label` |
| languages | Compositions and their lyrics language | `work`, `work_language`, `language` |
| songs | Recordings and tracks | `recording` (41 M rows), `track` (59 M rows) |

The largest loaded tables are `track` (59.0 M rows), `recording` (41.0 M), `release_country` (13.4 M), `medium` (6.5 M), `release` (5.9 M), `release_group` (4.6 M) and `artist` (3.0 M).

The raw dump is never modified. It stays outside the project folder (`C:/Users/Usuario/MusicBrainzRaw/mbdump`) and only `01_load.R` reads it.

### 2.1 Why this dataset

The brief asks for a dataset from a well-known repository such as Kaggle or WHO. MusicBrainz fills that role for music: it is the reference open music database, run by the non-profit MetaBrainz Foundation, and its identifiers are used by Wikipedia, Wikidata, the BBC and many music players. We downloaded it from the official export rather than from a second-hand copy. Most music datasets on Kaggle are small extracts of sources like this one, often undated and with no record of how they were cut. The core data is also CC0, so there is no licence problem with analysing it or showing it in a public app.

The main reason, though, is that it is rich enough to ask real questions. One source covers artists, genres, albums, songs, band members, instruments, labels and lyrics languages over almost 150 years and every country, so we could look at music over time, across the world and by artist. It also has the kind of problems a pre-cleaned teaching dataset doesn't. Volunteers write it, so 80% of artists have no begin year, and there are placeholder artists, impossible dates and extreme outliers, which gave the cleaning stage real work to do. The data is spread across many related tables, so integration (joining 48 tables by their keys) is a necessary step rather than an optional one. Finally, at 28 GB it doesn't fit in memory, which led to the DuckDB and dbplyr approach described in section 3.

## 3. Data loading (`01_load.R`)

The 48 tables are loaded into a single DuckDB database file, `data/musicbrainz.duckdb` (11.4 GB), instead of R data frames. The song tables alone are 4.7 GB (`recording`) and 8 GB (`track`), more than a laptop can hold in RAM. DuckDB runs inside R, reads the text files directly and stores them compressed on disk. Every table is then used with ordinary dplyr verbs through dbplyr, and only small results are brought into memory with `collect()`.

Before writing the loader we opened the raw files to check their format. They have no extension and no header row, are tab-separated UTF-8, write missing values as `\N` (PostgreSQL COPY format), keep empty text as an empty field, use no quoting and write booleans as `t`/`f`.

The script works in six steps:

1. It sets the project folder and the raw dump folder and lists the eight themes to load. The `songs` theme is 15 of the 20 GB, so it can be left out for a quick first run.
2. It reads `schema/mb_schema.csv` with `readr::read_csv()` and explicit column types. The file has one row per column (theme, table, position, column name, PostgreSQL type, DuckDB type), taken from the official `CreateTables.sql`.
3. For every file, it checks that the file exists and that its first 1,000 lines have exactly as many tab-separated fields as the schema says. If the schema version is wrong, the run stops here instead of halfway through a long load.
4. It creates each table with DuckDB's `read_csv()` using the schema's names and types, `nullstr = '\N'`, no quoting and `auto_detect = false`, so nothing is guessed. Errors are not ignored, so a table that loads has had every line parsed. Tables already in the database are skipped, and the smallest files go first so problems show up early.
5. It prints rows, columns and file size per table, and the final database size.
6. It takes a first look with `tbl(con, "artist")`, `glimpse()` and `count(type)`, which shows that dplyr verbs are translated to SQL and run inside DuckDB.

## 4. Data quality audit and cleaning (`02_audit.R`, `03_clean.R`)

Structurally the data is clean: we found no duplicate identifiers and no broken references. It is, however, very incomplete. 80% of artists have no begin year, 58% have no gender and 4.1 M songs have no length. For that reason the cleaning mostly labels and flags problems rather than deleting rows.

### 4.1 Audit

`02_audit.R` doesn't change anything. It measures each problem with dplyr queries that run inside DuckDB and saves the results to `output/audit.rds`. The checks are in six groups (A to F):

| Check | What was measured | Result |
| --- | --- | --- |
| A. Explicit missing values | NA per column of 12 main tables | Artist begin year missing for 79.9%, gender 57.6%, area 50.3%, type 22.7% |
| B. Implicit missing values | Empty text, placeholder artists | 39.1 M empty song comments; "Various Artists" (651,335 credits), "[unknown]" and "[no artist]" are among the 7 most credited artists |
| C. Duplicates | Unique keys, unique key pairs, shared names | 0 duplicated keys in 10 tables and 0 duplicated pairs in 5 link tables; 132,003 names are shared by 439,967 different artists |
| D. Outliers and impossible values | Dates, lifespans, release years, song length, tag votes, text | Begin years from −535 to 4428; album years from 29 to 3036; one song lasting 24 days (2,096,661,000 ms); 181,763 tags with 0 or negative votes |
| E. Inconsistencies | 12 foreign-key references | 0 orphan rows |
| F. Coverage | Share of rows with each analysis variable | Artist genre tag 7.2%, album genre tag 35.2%, work lyrics language 64.3% |

### 4.2 Cleaning

`03_clean.R` applies the decisions that came out of the audit. The raw tables are left untouched: each cleaned table is written next to the original with a `_clean` suffix. A small helper, `save_table()`, turns a dplyr pipeline into a database table with `sql_render()`, and the effect of every rule is saved to `output/cleaning_log.rds`.

| Problem | Decision | Effect |
| --- | --- | --- |
| Missing dates, area, song length | Left as NA; each analysis uses only rows that have its variable. Filling 80% of birth years with a mean would invent data. | Nothing removed |
| Missing artist or album type | Labelled "Unknown" so the rows still count in totals | 690,574 artists, 104,050 albums |
| Missing gender | "Not applicable" for groups, orchestras and choirs; "Unknown" for the rest | 696,890 not applicable, 1,059,251 unknown |
| Empty comments | Converted to NA | All comment columns |
| Placeholder artists | Kept, flagged with `is_placeholder` so they can be excluded | 17 flagged; bracketed real names such as "[Alexandros]" kept |
| Impossible artist dates | Set to NA: future years, year 0, end before begin, persons over 110 years. Old but possible dates (Sophocles) are kept. | 82 artists |
| Release years outside 1877–2026 | Set to NA (before the phonograph or in the future) | 391 albums, 373 country releases; range is now 1878–2026 |
| Label founding before 1450 or in the future | Set to NA | 30 labels |
| Songs over 24 hours | Set to NA | 229 songs |
| Unusual song lengths | Labelled with the 1.5 × IQR rule on the log scale, not removed. On the raw scale it would flag 2 M normal long tracks. | 2.06 M unusually short, 0.78 M unusually long |
| Tags with 0 or negative votes | Removed (rejected by the community) | 181,763 rows |
| Doubled backslashes in names | Restored to one backslash (an artefact of the export format) | 6 tables |

## 5. Integration and transformation (`04_integrate_transform.R`)

The cleaned tables are joined into four analysis tables inside DuckDB and then summarised into small `.rds` files in `data/analysis/`. The web app reads only these files, so it doesn't need the 11 GB database for its charts.

### 5.1 Integration (part A)

| Table | One row per | How it is built |
| --- | --- | --- |
| `area_country` | Area (city, region, country) | Walks up the `l_area_area` "part of" links until it reaches an area with an ISO country code. Both tables are small (120,000 rows), so this is done in R. |
| `artist_genre` | Artist × genre | A tag counts as a genre only if it is in MusicBrainz's curated genre list. Only 7% of artists carry a genre tag, but 35% of albums do, so artists also inherit the genre tags of albums credited to them (`artist_credit_name` → `release_group`). |
| `artist_profile` | Artist | Country, main genre (most votes, ties broken alphabetically) and discography size. Real artists with a known country are the population for the country charts. |
| `recording_year` | Song | A recording has no date of its own, so its year is the earliest first-release year of the albums it appears on (`track` → `medium` → `release` → `release_group`). |

### 5.2 Transformation (part B)

Each summary is a dplyr pipeline that runs in DuckDB and is then collected into R and saved with `saveRDS()`. Together with the correlation matrix from `05_explore.R`, the ten files take 785 KB.

| File | Rows | Content |
| --- | --- | --- |
| `genre_by_country.rds` | 40,710 | Artists per genre and country, and the genre's share of the country's tagged artists |
| `genre_by_year.rds` | 44,199 | Albums per genre and year, with share of tagged albums |
| `albums_by_year.rds` | 633 | Albums per year and type (album, single, EP...) |
| `band_roles.rds` | 10,330 | Band memberships by instrument or vocal role, gender and country |
| `song_length_by_year.rds` | 140 | Mean, median and quartiles of song length per year |
| `language_by_country.rds` | 2,295 | Lyrics languages of works by the country of their writer |
| `top_labels.rds` | 5,000 | Record labels ranked by number of releases |
| `song_length_by_genre.rds` | 1,383 | Song length by the artist's main genre |
| `song_length_by_genre_decade.rds` | 5,939 | The same, by decade |
| `artist_correlations.rds` | 7 | Spearman correlation matrix of 7 artist variables (written by `05_explore.R`) |

The brief asks for at least three dplyr functions. The script uses `select`, `filter`, `mutate`, `transmute`, `rename`, `arrange`, `distinct`, `count`, `group_by`, `summarise`, `inner_join`, `left_join`, `anti_join`, `union_all`, `bind_rows`, `case_when`, `if_else`, `coalesce`, `row_number`, `n_distinct` and dbplyr's `window_order`.

## 6. Exploratory analysis (`05_explore.R`)

`05_explore.R` draws ten ggplot2 figures, one per question, and prints the numbers needed to read each of them. The figures are saved as PNGs in `output/figures/`. The yearly series run from 1950 to 2025: earlier years have too few releases to be reliable, and 2026 is incomplete because the dump is from November 2026.

| Figure | Chart type | Finding |
| --- | --- | --- |
| G1 Releases per year by type | Lines, 4 series | Singles overtook albums in 2019 (78,478 singles against 72,010 albums) |
| G2 Genre share over time | Lines, 6 series | Pop and jazz declined while electronic music caught up with rock |
| G3 Genres by country | Heatmap | Rock or electronic leads in almost every country; France is the only top-12 country led by hip hop |
| G4 Women by role in bands | Ranked bars | Violinists are 47.5% women; drummers 4.1% and guitarists 6.1% |
| G5 Song length over time | Median with interquartile band | Songs grew longer until 2012 and have been getting shorter since |
| G6 Lyrics languages by country | Stacked share bars | English is the first lyrics language in Sweden and the second across northern Europe |
| G7 Largest record labels | Ranked bars | Columbia leads with 43,523 releases, far ahead of any other label |
| G8 Correlations between artist variables | Correlation matrix | Career length and number of releases are the most strongly linked pair |
| G9 Career length vs releases | Median and middle half per band of career length | Long careers mean many releases: Spearman correlation 0.89 |
| G10 Song length by genre | Median and middle half per genre | Song length differs clearly between genres |

All the figures use the same colours: a fixed six-colour palette for categories, always in the same order, a blue ramp for magnitudes, and blue and red around a neutral grey for correlations. Besides the graphs, the script prints descriptive statistics and the full correlation matrix, which it also saves as `artist_correlations.rds` for the web app.

### 6.1 Descriptive statistics

For the 1,137,725 real artists with at least one release:

| Variable | Artists with a value | Median | Mean | Max |
| --- | --- | --- | --- | --- |
| Release groups | 1,137,725 | 2 | 4.6 | 6,361 |
| Albums | 1,137,725 | 1 | 2.2 | 6,149 |
| Career length (years) | 1,089,790 | 1 | 5.6 | 137 |
| Number of genres | 1,137,725 | 0 | 1.8 | 135 |
| Year the artist began | 360,151 | 1993 | 1985 | 2026 |
| Average rating (0–100) | 64,683 | 100 | 92.5 | 100 |

All the counts are strongly right-skewed. The typical artist has 2 releases and a one-year career, while a few have thousands of releases. That is why the figures use medians and quartiles rather than means, and why the correlations use Spearman's rank method rather than Pearson's. Only 6% of artists have a rating, and most ratings are 100, so ratings don't tell us much.

### 6.2 Figures

#### G1. Releases per year by type

![G1 releases per year by type](../output/figures/g1_releases_by_year.png)

The most basic question is how much music came out each year and in what format, so this is a line chart with one line per release type. Releases grow slowly until the 1980s and then much faster. Albums led from the 1960s on, but singles climbed steeply after 2010 and overtook albums in 2019 (78,478 against 72,010). In 2025 there were 119,445 singles and 67,663 albums, and albums have fallen slightly since their peak in 2020.

This fits the move to streaming: artists now put out single tracks far more often than full albums. Singles are back to about half of all releases in the 2020s, compared with 15% in the 1990s, which is roughly where they were before the album era. Before 1950 almost everything is a single (78 rpm records). The few releases before 1890 are early cylinder and phonograph recordings, which the cleaning step kept because they are possible.

#### G2. Genre share over time

![G2 genre share over time](../output/figures/g2_genre_share_by_year.png)

To see which styles grew or shrank, we plotted each genre's share of tagged albums instead of raw counts, since counts go up for every genre as the catalog grows. Pop fell from 38.9% of tagged albums in the 1960s to 9.2% in the 2020s, and jazz from 21.9% to 4.9%. Electronic went from under 1% to over 30% by the 1990s and has stayed there. Rock peaked at 42.1% in the 1980s and dropped to 14% in the 2020s, while ambient (11.5%), experimental (12.8%) and hip hop (10.1%) grew.

No single genre dominates any more the way rock and pop once did. Part of this is probably about who tags the data rather than what people listen to: electronic and experimental scenes release a lot of music independently and are well represented among MusicBrainz editors.

#### G3. Genres by country

![G3 genres by country](../output/figures/g3_genres_by_country.png)

A heatmap of genre shares by country shows the whole table at once, and using shares makes large and small countries comparable. Rock or electronic is the top genre in 11 of the 12 countries with the most artists. Rock is strongest in Sweden (43.1%) and Finland (40.1%), electronic in the UK (37%) and the Netherlands (35%). France is the exception, with hip hop on top (30.2% of artists, 3.5 times the 12-country average).

The big genres are global, but each country has its own specialty. The script also lists the most distinctive genre of each country compared with the average: black metal in Finland, krautrock in Germany, italo-disco in Italy, gabber in the Netherlands, latin in Spain and drum and bass in the UK. These match what is generally known about each country's music, which is a good sign for the quality of the genre data.

#### G4. Share of women by role in bands

![G4 women by band role](../output/figures/g4_women_by_band_role.png)

The member and instrument links make it possible to measure gender balance in bands. The roles are shown as ranked bars with a line for the average. Women hold 14.8% of band roles where the member's gender is known, but this varies a lot by role: violin 47.5%, flute 40.5%, viola 39.9% and cello 33.4%, against lead vocals 23.3%, bass guitar 6.7%, guitar 6.1% and drums 4.1%.

Women are close to parity on orchestral instruments and strongly under-represented on the typical rock band instruments. One caveat: 8.7% of memberships have unknown gender, so the real shares could be slightly different.

#### G5. Song length over time

![G5 song length over time](../output/figures/g5_song_length_by_year.png)

The dataset has the length of tens of millions of songs, and whether songs are getting shorter is a well-known music-industry debate. We used the median with an interquartile band rather than the mean because of the extreme outliers found in the audit (including a 24-day "song"). The median rose from 2.6 minutes in 1964 to a peak of 3.8 minutes in 2012 and then fell to 3.4 minutes in 2025. The correlation between year and median length is +0.89 for 1950–1995 and −0.61 for 1995–2025.

Songs got longer with the LP and the CD, which removed the time limit of the 78 rpm single. The decline since then coincides with streaming, where a play only counts after 30 seconds and shorter songs mean more plays.

#### G6. Lyrics languages by country

![G6 lyrics languages by country](../output/figures/g6_language_by_country.png)

This figure looks at how far English has spread in songwriting outside English-speaking countries. Each bar is split into English, the country's most common other language, and everything else. In Sweden English is actually the first lyrics language (66.8% of works, against 29.3% in Swedish), and it is a clear second in Finland (31.2%), Austria (29.1%), Germany (35%) and the Netherlands (37.7%). Japan (5%), France (11.9%) and Israel (3.3%) write mostly in their own language.

Writers in northern Europe seem to use English to reach an international market, while countries with large home markets stick to their own language. In Spain, Spanish leads with 74.6%, but Catalan (6.3%) and Basque (1.4%) also appear, so the data does pick up regional languages.

#### G7. Largest record labels

![G7 top record labels](../output/figures/g7_top_labels.png)

A ranked bar chart of the largest labels shows who publishes music and how concentrated the industry is. Columbia leads with 43,523 releases, well ahead of Polydor (27,482), EMI (23,734) and RCA (23,164). Most of the top 15 are American or British, and among the 5,000 largest labels, US labels account for 35% of releases and UK labels for 16.5%.

A handful of historic labels, most of them now part of the three major groups, published a large share of catalogued music. The placeholder "[no label]" has 547,374 releases, more than ten times Columbia, which shows how much music is now self-released. We left it out of the chart because it isn't a real label.

#### G8. Correlations between artist variables

![G8 artist correlations](../output/figures/g8_artist_correlations.png)

The brief asks for correlations between variables, so this matrix shows every pair of the seven numeric artist variables. We used Spearman's rank correlation because the counts are so skewed (section 6.1). Career length and number of release groups are the most strongly linked pair (0.89), followed by career length and albums (0.60). The number of genres is moderately linked to output (0.44). Rating is weakly negative with everything (about −0.2 to −0.3), and begin year is slightly negative with output (−0.27 with albums).

Artists who stay active longer release more, and those who release more end up tagged with more genres. Ratings don't reward prolific artists: well-known artists get more votes, and more votes pull the average below 100. Artists who started recently simply haven't had as much time to release.

#### G9. Career length vs number of releases

![G9 career length vs releases](../output/figures/g9_career_vs_releases.png)

This is a closer look at the strongest pair in G8. A scatter plot of a million artists would just be an unreadable cloud, so we grouped artists by career length and plotted each group's median and middle half. The median number of releases rises steadily: 1 for a one-year career, 3 for 2–5 years, 6 for 11–20 years and 15 for over 40 years. The spread grows as well; for careers over 40 years the middle half runs from 6 to 38 releases.

The relationship is strong and monotonic, as the Spearman value of 0.89 suggested, but a long career on its own doesn't guarantee a large output. It's also striking that 584,755 artists, more than half, have a career of only one year: most catalogued artists are one-off projects.

#### G10. Song length by the artist's genre

![G10 song length by genre](../output/figures/g10_song_length_by_genre.png)

G5 shows how song length changed over time; this figure checks whether it also depends on style. As in G5, it uses the median and middle half because of the outliers. Among the 20 largest genres, punk has the shortest songs (median 2.6 minutes), followed by country (3.0). Black metal (4.7), electronic (4.25) and ambient (4.25) have the longest, and ambient and experimental have the widest spread. Among smaller genres, grindcore songs last only 1.3 minutes, while harsh noise wall pieces last 19.4.

Genre turns out to matter more than era. The gap between punk and black metal (about 2 minutes) is bigger than the whole change over time in G5 (about 1.2 minutes). Genres made for radio or for energy have short songs, while genres built around atmosphere or dancing, such as ambient, techno (5.7) and deep house (5.7), have long ones. Hip hop songs shortened more than those of any other of the ten largest genres, from 4.35 minutes in the 1980s to 2.88 in the 2020s.

## 7. Web application (`app.R`)

The Shiny app has nine chart pages, one for each figure except G9, whose finding is shown on the Artist variables page. Every chart has filters that change what is drawn and shows exact values on hover. The app is built with Shiny 1.14 and bslib 0.12, and the ggplot2 charts are made interactive with `plotly::ggplotly()`. The charts only read the `.rds` summaries; the Recommendations page also reads the database and the recommender model.

### 7.1 Pages

| Menu | Page | What the user can do |
| --- | --- | --- |
| Overview | Overview | Read the headline stats (from `output/audit.rds`) and nine story cards, one per chart page; jump to a chart or to the recommender |
| Music over time | Releases, Genres over time, Song length | Pick years, release types or genres; switch between counts and shares |
| Around the world | Genres by country, Lyrics languages, Labels | Pick countries, genres or the number of labels shown |
| Artists | Band roles, Songs by genre, Artist variables | Filter roles by country, view song length overall or by decade, read the correlation matrix |
| Recommendations | Recommendations | Search an artist, song or album and get similar music (section 8) |

All chart pages share the same layout: filters in a sidebar on the left and a card on the right. The card has the finding as its title, a **Chart** tab, a **Data** tab with the exact table behind the chart, and a short note at the bottom on how to read it.

### 7.2 How the code is organised

At start-up the app reads each summary once and prepares it for the charts (for example, the share of each release type within its year). A `stories` list holds one entry per page with its menu, title, headline and description; both the overview cards and the chart headers are built from it, so each headline is only written once. Two helpers, `chart_tab()` and `story_card()`, build every chart page and overview card from that list, which keeps all pages consistent.

On the server side there is one `renderPlotly()` and one `renderTable()` per page, each reacting to that page's filters, and `observeEvent()` handlers link the overview buttons to the pages with `nav_select()`. Every ggplot goes through `to_plotly()`, which converts it to plotly with a common style (system font, clean hover labels, transparent background).

### 7.3 Design

The app has a dark navy navigation bar (`#0d1b2e`) with the Beyond the Beat logo, an off-white page background (`#f9f9f7`) and a single blue accent (`#2a78d6`), the same blue as in the static figures. The logo and the browser-tab icon are in `www/`. The overview opens with a full-width banner, "Nearly 150 years of recorded music, in numbers", and two buttons: **Start exploring** and **Find similar music**. We checked the layout at both desktop and mobile widths.

To run it locally: `shiny::runApp("<project folder>")`, or `music-recommender/start.ps1 -WithOllama` to start the local language model as well.

### 7.4 Interface

The screenshots below were taken from the running app at a width of 1440 pixels.

The **Overview** shows the headline numbers from the audit and then one card per finding, grouped by menu. Each card's **Explore** link opens its chart page.

![App overview page](screenshots/app_overview.png)

On the **Releases** page (Music over time), the year slider, the type checkboxes and the count/share switch all redraw the chart, and hovering over a line shows the exact value.

![Releases page](screenshots/app_rel.png)

Every chart page also has a **Data** tab with the numbers behind the chart, filtered the same way.

![Data tab of the Releases page](screenshots/app_data_tab.png)

**Genres over time**: choose up to six genres and a year range.

![Genres over time page](screenshots/app_gen.png)

**Song length**: median and middle 50% by year, with the mean as an option.

![Song length page](screenshots/app_sl.png)

**Genres by country** (Around the world): pick up to 15 countries and the number of genres in the heatmap.

![Genres by country page](screenshots/app_gc.png)

**Lyrics languages**: pick up to 20 countries and sort them by the share of English or by the number of works.

![Lyrics languages page](screenshots/app_lang.png)

**Labels**: filter by the label's country, choose how many labels to show, and include or exclude the "[no label]" placeholder.

![Labels page](screenshots/app_lab.png)

**Band roles** (Artists): filter by the member's country and by role family (instruments or vocals), and set the number of roles and the minimum number of members per role.

![Band roles page](screenshots/app_br.png)

**Songs by genre**: song length by genre for all years or for a single decade, sorted by median length or by number of songs.

![Songs by genre page](screenshots/app_sg.png)

**Artist variables**: choose which variables go into the correlation matrix.

![Artist variables page](screenshots/app_cor.png)

**Recommendations**: here a search for "Portishead" finds the artist in the catalog and lists related artists with their shared genres and shared credits (section 8).

![Recommendations page with results for Portishead](screenshots/app_recommend.png)

## 8. Music recommender (`music-recommender/`)

The recommender suggests artists and songs similar to one the user picks. It combines genre similarity with a logistic regression trained on shared credits, which ranks real collaborators above random artists of the same genre with a holdout AUC of 0.783. MusicBrainz has no listening history or audio, so the recommendations come from catalog relationships, not from sound or user behaviour. A search for Portishead, for example, returns Massive Attack, Morcheeba, Bonobo and Tricky.

### 8.1 Training (`train.R`)

`train.R` opens the project database read-only and writes a separate 221 MB model file, `model/artists.duckdb`. It works in four steps:

1. It takes the 3,041,865 real artists from `artist_profile`, with placeholders removed.
2. It gives each of the 574,514 genre-tagged artists a vector over 1,839 genres. A genre's weight is ln(1 + votes) × IDF, so rare genres count more than common ones, and each vector is scaled to length 1.
3. It builds labelled pairs. Two artists credited together on a release with 2 to 4 artists form a positive pair (there are 2,150,614 such pairs). A random artist of the same main genre who never shared a credit forms a negative pair.
4. It fits a logistic regression (`glm`, binomial) on 38,293 pairs and tests it on 9,554 held-out pairs.

| Variable | Meaning | Coefficient |
| --- | --- | --- |
| `cosine` | Genre-profile cosine similarity | −0.03 |
| `log_shared` | ln(1 + number of shared genres) | +1.15 |
| `year_gap` | Gap between first release years, scaled to 25 years, capped at 60 | −0.84 |
| `same_country` | Both artists from the same country | +1.82 |

Coming from the same country, sharing genres and being from a similar era all predict collaboration. Cosine similarity adds almost nothing once the number of shared genres is known, because the negative pairs were drawn from the same main genre.

### 8.2 Ranking (`model.R`, `recommendations.R`, `catalog.R`)

For a chosen artist, candidates that share genres or credits are scored as:

```
score = (0.65 × cos + 0.25 × p_collab + 0.10 × credits) × (0.70 + 0.30 × popularity)
```

Here `cos` is the genre cosine, `p_collab` is the logistic model's probability and `credits` is the shared credit count scaled to between 0 and 1. `popularity` is the artist's rating count, also scaled to between 0 and 1, so well-known artists get a boost without hiding niche ones. Song recommendations also use recording tags, year, duration and rating count, and album searches start from the album's credited artists. `catalog.R` handles search-as-you-type across artists, songs and albums.

### 8.3 Natural-language search (`llm.R`)

A local Qwen3 4B model, run through Ollama, turns a request such as "Recommend songs like Teardrop by Massive Attack" into a structured search (query, artist, kind and what to recommend). The model's output is forced to follow a JSON schema. `llm.R` only accepts a local address (`127.0.0.1`, `localhost` or `::1`) and rejects cloud models, so the request text never leaves the machine. The model only interprets the request; the recommendations themselves still come from the catalog.

## 9. Deployment (`deploy/`)

The app is packaged with Docker so it can run on a home Linux server (64 GB of RAM, no GPU) and be reached over HTTPS on a personal domain. We haven't tested this setup on the server yet. The step-by-step guide is in `deploy/README.md`.

| File | Role |
| --- | --- |
| `Dockerfile` | Builds the app image on `rocker/r-ver:4.5.3` with binary packages from Posit Package Manager. Checks that duckdb is at least 2.0.0, the version that wrote the database, and runs the app as a non-root user on port 3838. |
| `docker-compose.yml` | Runs the app, the Ollama language model and one way in from the internet |
| `Caddyfile` | Reverse proxy with automatic HTTPS certificates (used with the `caddy` profile) |
| `../.dockerignore` | Keeps the 11 GB database, the model and the figures out of the image |

The database and the recommender model are mounted read-only from the server's disk instead of being copied into the image, so the image stays small and a new dump doesn't need a rebuild.

Ollama shares the app container's network (`network_mode: service:app`) and listens only on `127.0.0.1:11434`. That way `llm.R`'s local-only rule still holds without any code changes, and Ollama can't be reached from outside. It runs on the CPU, and the model stays loaded (about 3 GB of RAM) so the first answer isn't slow.

There are two ways to expose the app, chosen with a Compose profile. `--profile tunnel` runs Cloudflare Tunnel, which needs no router changes; `--profile caddy` runs Caddy, which needs ports 80 and 443 forwarded on the router. Secrets (`TUNNEL_TOKEN`, `DOMAIN`) go in `deploy/.env`, not in the code. Every service uses `restart: unless-stopped`, so the site comes back on its own after a reboot.

## 10. How to reproduce

The whole project can be rebuilt from the raw dump by running the five scripts in order and then starting the app. It needs R 4.5 or later with duckdb 2.0.0 or later, about 30 GB of free disk for the dump and the database, and around 1 GB more for the recommender model.

The pipeline uses DBI, duckdb, dbplyr, dplyr, tidyr, readr, ggplot2 and scales; the app also needs shiny, bslib, plotly, httr and jsonlite. Ollama with `qwen3:4b` is optional and only needed for natural-language search.

1. Download the MusicBrainz full export (mbdump) and set `mb_dir` in `01_load.R` to its folder.
2. Open the project folder in R (or `setwd()` to it). Every script expects it as the working directory.
3. Run `01_load.R` to build `data/musicbrainz.duckdb`. This is the longest step.
4. Run `02_audit.R`, then `03_clean.R`.
5. Run `04_integrate_transform.R` to create the analysis tables and `data/analysis/*.rds`.
6. Run `05_explore.R` to draw the ten figures.
7. Optionally, run `music-recommender/train.R` to build the recommender model.
8. Start the app with `shiny::runApp(".")`, or follow `deploy/README.md` to put it online.

```
R project/
  01_load.R ... 05_explore.R     pipeline scripts, run in order
  app.R                          Shiny web app
  www/                           logo and favicon used by the app
  schema/mb_schema.csv           column names and types of the 48 tables
  data/
    musicbrainz.duckdb           loaded and cleaned database (11.4 GB, not in git)
    analysis/*.rds               10 summaries read by the app (785 KB)
  output/
    audit.rds, cleaning_log.rds  results of the audit and of every cleaning rule
    figures/g1 ... g10 .png      static figures
  music-recommender/             recommender code; model/ holds the trained model (not in git)
  deploy/                        Dockerfile, docker-compose.yml, Caddyfile, guide
  docs/
    DOCUMENTATION.md             this document
    screenshots/                 pictures of the web app interface
    project_instructions.pdf     the assignment
```

## 11. Conclusions and limitations

The project shows that a 28 GB database can be cleaned and analysed on an ordinary laptop with dplyr, as long as the data stays in DuckDB and only small results are brought into R. The main lessons, though, are about the data itself. MusicBrainz is structurally sound (no duplicate keys, no broken references) but very unevenly filled in, so every finding rests on the subset of rows that has the variable it needs.

The results have some limitations:

- Coverage is biased. Only 7% of artists carry their own genre tag and 20% have a begin year, so the genre and career findings describe the documented part of the catalog, which leans towards Western, popular and well-catalogued music.
- MusicBrainz grows as volunteers add music, so recent years and some countries are better covered than others. Release counts measure what was catalogued, not what was actually published.
- Artists inherit the genres of their albums, which can blur artists who work across several styles.
- The recommender uses shared credits as a stand-in for "similar" because there is no listening data. The holdout AUC (0.783) measures how well it finds collaborators, not how much listeners would like the suggestions.
- The Docker setup is validated but hasn't run on the server yet, and we haven't tested several users at once on the read-only database.
