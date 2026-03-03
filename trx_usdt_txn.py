import random
import time
from decimal import Decimal
from datetime import datetime, timedelta
from tronpy import Tron
from tronpy.keys import PrivateKey

# Connect to TRON Nile testnet
client = Tron(network='nile')

file_path = '.trx_usdt_txn.txt'

# Example usage
min_amount = 0.07  # Minimum amount of USDT to send
max_amount = 0.3  # Maximum amount of USDT to send

# Addresses and private key
sender_address = "TRHiMXamBbce4n5eN5BpGGSMKu1s4t2Kqy"
private_key_hex = "42bdf781a871f8d1f67d6f4e51a9482ef1fb1eed2d75fb64cd572b4aba63d082"  # Replace with your actual private key

# List of 10 addresses
addresses = [
    "TGBGh5A8g6yBLmbcrmYNjg4KDdP47MDUFb", "TLrVmwetjzKcun6ByriVM3EsT7APeTWJME", "TTPdCYhVhHmv9DgdMsK8V83Nu6JkVyBTjp", "TGSHGRQY4CmQL9hNUnMcWiTH7LXhRBfoUT", "TMrd7FzeJvuC3HVuFf9hMMthjn92VXSVBk",
    "TLGpjzjaerRznKfVp8Ma4tgD7MUwREQBtP", "TXxYGSPxi1FmTZzipbsXw5UJKLKNogC4hh", "TXMV78YqZY7kqEZZk1wEogdiyXUSX6HU8R", "TE3vVrDaSCsSZuVA9rWMb9ektemQ2Fvuct", "TCzgQ65NxEKzKBbD58W3SZK28nEpXCZAqY",
    "TQQDqs82qHHDxdxxZLm6z6EtSrwNb58quW", "TSvjKsvHvUeJ6kGdyvKfk6kd7vXL4otRtN", "TWpHNN6UXhCro4XFzStiJnFepvvfPfQxN4", "TUKQzw57rMFPyZJ9VCbRwn56WPTYQpcbcX", "THKjFaNNZyXjz3CUuK4uQBDBCt9pWTrRe5", "TEi6jKhuMvZUGv1YSUSeMNmKYi3Y4dCRqK"
]

random_posts = [False,False, False, True, False, False, False, False, True, False, False, False, False]


def save_current_timestamp_to_file() -> None:
    current_time = datetime.now()
    with open(file_path, 'w') as file:
        file.write(current_time.isoformat())


def get_timestamp_from_file() -> datetime:
    try:
        with open(file_path, 'r') as file:
            timestamp_str = file.read().strip()
            return datetime.fromisoformat(timestamp_str)
    except Exception:
        return datetime.now() - timedelta(days=1)


def proceed_if_time_exceeds_tem_min() -> bool:
    try:
        saved_timestamp = get_timestamp_from_file()
        current_time = datetime.now()
        time_difference = current_time - saved_timestamp
        if time_difference > timedelta(minutes=10):
            return True
        else:
            return False
    except FileNotFoundError:
        print("Timestamp file not found. Please save a timestamp first.")
        return False

# USDT contract address on TRON Nile testnet
usdt_contract_address = "TXLAQ63Xg1NAzckPwKHvzw7CSEmLMEqcdj"

# Create a private key object
private_key = PrivateKey(bytes.fromhex(private_key_hex))

def get_random_amount(min_amount, max_amount):
    return Decimal(random.uniform(float(min_amount), float(max_amount)))

# Function to check USDT balance
def check_balance(address):
    contract = client.get_contract(usdt_contract_address)
    balance = contract.functions.balanceOf(address)
    return Decimal(balance) / Decimal(10 ** 6)

# Function to send USDT
def send_usdt(sender, recipient, amount, private_key):
    contract = client.get_contract(usdt_contract_address)
    txn = (
        contract.functions.transfer(recipient, int(amount * 10 ** 6))
        .with_owner(sender)
        .fee_limit(4_000_000)  # Set a fee limit
        .build()
        .sign(private_key)
    )
    result = txn.broadcast().wait()
    return result

# Main function to send USDT to 5 random addresses
def send_usdt_to_random_addresses(sender, addresses, min_amount, max_amount, private_key):
    if proceed_if_time_exceeds_tem_min():
        random_post = random.sample(random_posts, 1)
        if random_post[0]:
            balance = check_balance(sender)
            print(f"Sender's USDT balance: {balance} USDT")

            selected_addresses = random.sample(addresses, 1)
            for address in selected_addresses:
                amount = get_random_amount(min_amount, max_amount)
                if amount > balance:
                    print(f"Insufficient balance to send {amount:.6f} USDT to {address}. Skipping...")
                    continue
                result = send_usdt(sender, address, amount, private_key)
                print(f"Sent {amount:.6f} USDT to {address}. Result: {result}")
                balance -= amount
                time.sleep(1)  # Add a short delay between transactions to avoid nonce issues
            save_current_timestamp_to_file()
        else:
            print("skipping..")

send_usdt_to_random_addresses(sender_address, addresses, min_amount, max_amount, private_key)
