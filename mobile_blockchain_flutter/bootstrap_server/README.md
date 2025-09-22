# Bootstrap & Signaling Server

This is a minimal Flask server for peer discovery and WebRTC signaling in the Mobile Blockchain Flutter project. It does **not** store blockchain state—it's purely a rendezvous point to help mobile nodes find each other.

## Endpoints
- `POST /register`: Register a node (body: `{"id": "peer_id", "type": "offer|answer|ice"}`). Returns node ID.
- `GET /peers`: Get list of active peers (JSON: `[{"id": "...", "timestamp": "..."}]`)
- `POST /signal`: Relay signaling messages (body: `{"from": "id", "to": "id", "type": "offer|answer|ice", "data": "..."}`)
- `POST /unregister`: Remove a node (body: `{"id": "peer_id"}`)
- `GET /status`: Health check (returns `{"status": "ok"}`)

## Run & Deploy
1. `pip install -r requirements.txt`
2. `python app.py` (dev mode, http://localhost:5000)
3. Production: `gunicorn -w 4 -k eventlet -b 0.0.0.0:5000 app:app`
4. Deploy: Heroku, AWS, or any VPS. Use HTTPS for prod.

## Notes
- In-memory storage (peers expire after 5min inactivity).
- CORS enabled for Flutter origins.
- Scale with Redis for prod if needed.

---
Part of Mobile Blockchain Flutter.