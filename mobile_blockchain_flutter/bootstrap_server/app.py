from flask import Flask, request, jsonify
from flask_cors import CORS
import time
import uuid
from typing import Dict, List
import threading
import logging

app = Flask(__name__)
CORS(app)

logging.basicConfig(level=logging.INFO, format='%(asctime)s - %(levelname)s - %(message)s')

shared_lock = threading.Lock()
peers: Dict[str, float] = {}
peer_stats: Dict[str, Dict] = {}
SIGNALING_ROOM: Dict[str, List[Dict]] = {}
signals_relayed_count: int = 0
PEER_TIMEOUT = 300
CLEANUP_INTERVAL = 60

def cleanup_peers():
    current_time = time.time()
    expired = [pid for pid, ts in peers.items() if current_time - ts > PEER_TIMEOUT]
    if not expired:
        return
    with shared_lock:
        for pid in expired:
            if pid in peers:
                peers.pop(pid, None)
                SIGNALING_ROOM.pop(pid, None)
                peer_stats.pop(pid, None)
                logging.info(f"Cleaned up expired peer: {pid}")

def periodic_cleanup():
    try:
        cleanup_peers()
    except Exception as e:
        logging.error(f"Error during periodic peer cleanup: {e}", exc_info=True)
    finally:
        threading.Timer(CLEANUP_INTERVAL, periodic_cleanup).start()

threading.Timer(CLEANUP_INTERVAL, periodic_cleanup).start()

@app.route('/status', methods=['GET'])
def status():
    return jsonify({"status": "ok"})

@app.route('/register', methods=['POST'])
def register():
    try:
        data = request.get_json(force=True) or {}
        peer_id = data.get('id', str(uuid.uuid4()))
        with shared_lock:
            peers[peer_id] = time.time()
        cleanup_peers()
        logging.info(f"Registered peer: {peer_id}")
        return jsonify({"id": peer_id})
    except Exception as e:
        logging.error(f"Failed to register peer: {e}")
        return jsonify({"error": str(e)}), 400

@app.route('/peers', methods=['GET'])
def get_peers():
    cleanup_peers()
    with shared_lock:
        peer_list = [{"id": pid, "timestamp": ts} for pid, ts in peers.items()]
    return jsonify(peer_list)

@app.route('/signal', methods=['POST'])
def signal():
    try:
        data = request.get_json(force=True) or {}
        from_id = data.get('from')
        to_id = data.get('to')
        msg_type = data.get('type')
        msg_data = data.get('data')
        if not all([from_id, to_id, msg_type, msg_data]) or from_id not in peers or to_id not in peers:
            logging.warning(f"Invalid signal request: from={from_id}, to={to_id}, type={msg_type}")
            return jsonify({"error": "Invalid request or peer not found"}), 400
        with shared_lock:
            if to_id not in SIGNALING_ROOM:
                SIGNALING_ROOM[to_id] = []
            SIGNALING_ROOM[to_id].append({"from": from_id, "type": msg_type, "data": msg_data})
            global signals_relayed_count
            signals_relayed_count += 1
        logging.info(f"Relaying signal: from={from_id}, to={to_id}, type={msg_type}")
        return jsonify({"status": "signaled"})
    except Exception as e:
        logging.error(f"Signal error: {e}")
        return jsonify({"error": str(e)}), 400

@app.route('/report_stats', methods=['POST'])
def report_stats():
    try:
        data = request.get_json(force=True) or {}
        peer_id = data.get('peer_id')
        stats = data.get('stats')
        if not peer_id or not stats or peer_id not in peers:
            logging.warning(f"Invalid stats report from peer: {peer_id}")
            return jsonify({"error": "Invalid request or peer not found"}), 400
        with shared_lock:
            peer_stats[peer_id] = {
                "stats": stats,
                "timestamp": time.time()
            }
        logging.info(f"Received stats report from peer: {peer_id}")
        return jsonify({"status": "stats received"})
    except Exception as e:
        logging.error(f"Stats report error: {e}")
        return jsonify({"error": str(e)}), 400

@app.route('/api/network_stats', methods=['GET'])
def network_stats():
    cleanup_peers()
    with shared_lock:
        current_peers = list(peers.keys())
        current_peers.sort()
        total_blocks = 0
        current_leader = None
        if peer_stats:
            valid_stats = {pid: s for pid, s in peer_stats.items() if pid in peers}
            if valid_stats:
                longest_chain_peer = max(valid_stats.values(), key=lambda x: x['stats'].get('chain_length', 0))
                total_blocks = longest_chain_peer['stats'].get('chain_length', 0)
        if current_peers and total_blocks > 0:
            leader_index = total_blocks % len(current_peers)
            current_leader = current_peers[leader_index]
        stats = {
            "total_registered_peers": len(peers),
            "total_signals_relayed": signals_relayed_count,
            "total_blocks": total_blocks,
            "total_transactions": None,
            "current_leader": current_leader
        }
    return jsonify(stats)

@app.route('/signals', methods=['GET'])
def get_signals():
    try:
        peer_id = request.args.get('peer_id')
        if not peer_id or peer_id not in peers:
            logging.warning(f"Signal request for invalid peer: {peer_id}")
            return jsonify({"error": "Invalid or unknown peer_id"}), 400
        with shared_lock:
            signals = SIGNALING_ROOM.pop(peer_id, [])
        if signals:
            logging.info(f"Sent {len(signals)} signals to peer: {peer_id}")
        return jsonify(signals)
    except Exception as e:
        logging.error(f"Get signals error: {e}")
        return jsonify({"error": str(e)}), 400

@app.route('/signal/<from_id>/<to_id>', methods=['GET'])
def get_specific_signals(from_id, to_id):
    try:
        if to_id not in peers:
            logging.warning(f"get_specific_signals for unknown 'to' peer: {to_id}")
            return jsonify({"error": "Invalid or unknown 'to' peer_id"}), 400
        with shared_lock:
            all_signals_for_to = SIGNALING_ROOM.get(to_id, [])
            filtered_signals = [s for s in all_signals_for_to if s['from'] == from_id]
            if not filtered_signals:
                return jsonify([])
            remaining_signals = [s for s in all_signals_for_to if s['from'] != from_id]
            if remaining_signals:
                SIGNALING_ROOM[to_id] = remaining_signals
            else:
                SIGNALING_ROOM.pop(to_id, None)
            logging.info(f"Sent {len(filtered_signals)} specific signals from {from_id} to {to_id}")
        return jsonify(filtered_signals)
    except Exception as e:
        logging.error(f"Get specific signals error: {e}")
        return jsonify({"error": str(e)}), 400

@app.route('/unregister', methods=['POST'])
def unregister():
    try:
        data = request.get_json(force=True) or {}
        peer_id = data.get('id')
        with shared_lock:
            peers.pop(peer_id, None)
            SIGNALING_ROOM.pop(peer_id, None)
            peer_stats.pop(peer_id, None)
        logging.info(f"Unregistered peer: {peer_id}")
        return jsonify({"status": "unregistered"})
    except Exception as e:
        logging.error(f"Unregister error: {e}")
        return jsonify({"error": str(e)}), 400

if __name__ == '__main__':
    app.run(debug=True, host='0.0.0.0', port=5000)