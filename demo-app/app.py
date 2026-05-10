import os, time, socket
from flask import Flask, jsonify

app = Flask(__name__)
START_TIME = time.time()
ENV_ID   = os.environ.get("ENV_ID",   "unknown")
ENV_NAME = os.environ.get("ENV_NAME", "unknown")

@app.route("/")
def index():
    return jsonify({
        "message": "Hello from sandbox!",
        "env_id": ENV_ID,
        "env_name": ENV_NAME,
        "hostname": socket.gethostname(),
        "uptime_seconds": round(time.time() - START_TIME, 1)
    })

@app.route("/health")
def health():
    return jsonify({
        "status": "healthy",
        "env_id": ENV_ID,
        "uptime_seconds": round(time.time() - START_TIME, 1),
        "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    })

@app.route("/info")
def info():
    return jsonify({
        "env_id": ENV_ID,
        "env_name": ENV_NAME,
        "hostname": socket.gethostname(),
        "pid": os.getpid()
    })

if __name__ == "__main__":
    port = int(os.environ.get("PORT", 3000))
    print(f"[{ENV_NAME}] Starting on port {port}")
    app.run(host="0.0.0.0", port=port, debug=False)
