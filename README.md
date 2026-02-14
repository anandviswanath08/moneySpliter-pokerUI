# Poker UI (Flutter)

Single Flutter UI that runs as a static website and as iOS/Android app.

## Features
- Add players with an initial buy-in (50 chips, $5)
- Rebuy from the bank (+50 chips, +1 buy)
- Return buy to the bank (-50 chips, -1 buy)
- Always shows total chips value and total money split
- Voice summary uses the OS default voice/language (iOS/Android)

## Run on web
```
flutter pub get
flutter run -d chrome
```

## Run the backend API (required for game ID + server calculations)
```
python3 /Users/viananth/work/MyCoding/Vibecoding/moneySpliter/poker_money_api.py
```

## Build static web
```
flutter build web
```

## Run on iOS/Android
```
flutter run
```
