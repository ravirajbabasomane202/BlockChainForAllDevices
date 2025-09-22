# Mobile Blockchain Flutter

## Business/Product Overview

Mobile Blockchain Flutter is a revolutionary mobile-first blockchain platform designed to empower everyday users with a seamless, energy-efficient, and offline-capable decentralized network. Unlike traditional blockchains (e.g., Bitcoin, Ethereum) that rely on energy-intensive Proof-of-Work or complex setups requiring desktops/servers, this project turns **every smartphone into a full blockchain node**. 

### Key Differentiators
- **Mobile-First Consensus**: Rotating leader election + Proof-of-Contribution (PoC) rewards users for real-world contributions like bandwidth sharing, transaction relaying, and storage provision—without mining.
- **Offline-First Design**: Queue transactions locally and sync seamlessly when back online. Perfect for intermittent connectivity in emerging markets.
- **Energy-Efficient**: No PoW; runs smoothly on low-end Android devices (e.g., <2GB RAM), promoting "green" crypto.
- **Consumer-Friendly UI**: Wallet looks and feels like Paytm or Google Pay—no "gas fees" or "wallets," just "send money" via QR, contacts, or NFC handshakes.
- **Built-in DID**: Lightweight Decentralized Identity tied to device keys for secure, pseudonym ous logins.
- **Extensible Local API**: Expose blockchain state via local HTTP server for integration with other apps (e.g., DeFi wallets, social apps).

### Vision
Imagine a world where your phone earns tokens by simply staying online and helping the network—while you send money to friends offline via QR scan, and it settles automatically. This blockchain is for the 5B+ mobile users, not just tech elites. Tokens (MBT) reward "green" participation, fostering a sustainable economy.

## Quick Start

### Prerequisites
- Flutter SDK (v3.10+)
- Python 3.8+ for Flask server
- Android/iOS emulator or device

### Run the Bootstrap Server
1. `cd bootstrap_server`
2. `pip install -r requirements.txt`
3. `python app.py` (runs on http://localhost:5000)
4. For production: `gunicorn -w 4 -k eventlet -b 0.0.0.0:5000 app:app`

### Run the Flutter App
1. `cd flutter_app`
2. Update `lib/utils/constants.dart` with your bootstrap server URL (e.g., `http://your-server:5000`).
3. `flutter pub get`
4. `flutter run` (on Android/iOS)

### Testing
- Run unit tests: `cd flutter_app && flutter test`
- For end-to-end: Start server, run app on 2+ devices, send a test transaction via QR.

## Architecture
- **Flutter App**: Full node with P2P (WebRTC), blockchain logic, wallet UI.
- **Flask Server**: Stateless bootstrap for peer discovery & WebRTC signaling (no chain state).

## License
RBM. Contribute via PRs!

---
Built with ❤️ by Grok.