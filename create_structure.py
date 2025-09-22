import os

# Define the folder and file structure
structure = {
    "mobile_blockchain_flutter": {
        "flutter_app": {
            "lib": {
                "": ["main.dart"],
                "blockchain": [
                    "blockchain.dart",
                    "block.dart",
                    "transaction.dart",
                    "consensus.dart",
                    "crypto.dart",
                ],
                "network": [
                    "p2p_service.dart",
                    "message.dart",
                    "bootstrap.dart",
                ],
                "storage": [
                    "db_service.dart",
                    "state_store.dart",
                ],
                "services": [
                    "key_service.dart",
                    "wallet_service.dart",
                    "reward_service.dart",
                ],
                "ui": {
                    "screens": [
                        "home_screen.dart",
                        "wallet_screen.dart",
                        "qr_screen.dart",
                        "settings_screen.dart",
                    ],
                    "widgets": [
                        "block_tile.dart",
                        "tx_tile.dart",
                        "peer_tile.dart",
                        "reward_tile.dart",
                    ],
                },
                "utils": [
                    "logger.dart",
                    "constants.dart",
                ],
            },
            "": ["pubspec.yaml"],
            "test": [
                "blockchain_test.dart",
                "transaction_test.dart",
                "consensus_test.dart",
                "reward_test.dart",
            ],
        },
        "bootstrap_server": [
            "app.py",
            "requirements.txt",
            "README.md",
        ],
        "": ["README.md"],
    }
}


def create_structure(base_path, structure):
    for name, content in structure.items():
        folder_path = os.path.join(base_path, name)
        if isinstance(content, dict):
            # Create folder
            os.makedirs(folder_path, exist_ok=True)
            # Recurse inside
            create_structure(folder_path, content)
        elif isinstance(content, list):
            # Create folder
            os.makedirs(folder_path, exist_ok=True)
            # Create files
            for file_name in content:
                file_path = os.path.join(folder_path, file_name)
                with open(file_path, "w", encoding="utf-8") as f:
                    f.write("")  # Empty file


if __name__ == "__main__":
    base_dir = "."  # current directory
    create_structure(base_dir, structure)
    print("✅ Project structure created successfully!")
