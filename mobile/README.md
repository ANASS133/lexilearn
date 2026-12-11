# LexiLearn Mobile

Offline-first vocabulary-learning Flutter application supporting **English (`en`)**, **French (`fr`)**, and **German (`de`)**, with translation targets in English, French, German, and Arabic (`ar`).

## Features

- **Home Dashboard**: Real-time vocabulary totals, due count, learned count, daily review goal progress, quick actions, recent words, and cloud sync status.
- **Vocabulary Management**: Full CRUD, search, language & due-only filtering, alphabetical/recent sorting, duplicate detection (`normalized_word + language`), and word detail view.
- **Flashcards (SM-2)**: Spaced-repetition review flow with `Again`, `Hard`, `Good`, and `Easy` ratings, interval previews, and session summaries. Compatible with `browser-extension/review.js`.
- **Multiple-Choice Quiz**: Up to 10 randomized questions with up to 4 distinct options, instant feedback, and local score history.
- **Pronunciation**: Platform text-to-speech (`flutter_tts`) for English, French, German, and Arabic with graceful fallback when voices are unavailable.
- **Statistics**: Real SQLite metrics including total words, due cards, completed reviews, learning streak, 7-day activity chart, language breakdown, and quiz accuracy.
- **Offline-First Sync Architecture**: Durable `sync_queue`, soft-delete tombstones, UTC timestamps, and conflict-aware merge ready for Supabase.

## Running Locally

```bash
cd mobile
flutter pub get
flutter run
```

### Running with Supabase Cloud Sync (Optional)

When your Supabase project and `vocabulary` table (with Row Level Security) are ready, pass your credentials via `--dart-define`:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_ANON_KEY
```

Without these flags, LexiLearn runs 100% locally in offline-only mode.
