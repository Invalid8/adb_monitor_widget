#!/usr/bin/env python3
import subprocess
import re
import json
import sys

def main():
    try:
        # Try to generate QR automatically
        result = subprocess.run(["adb", "pair", "--qr"], capture_output=True, text=True)
        output = result.stdout.strip() + result.stderr.strip()

        # Check if output contains IP:PORT and 6-digit code
        match = re.search(r"(\d+\.\d+\.\d+\.\d+:\d+).*?(\d{6})", output)
        if match:
            ip_port = match.group(1)
            code = match.group(2)
            pairing_string = f"{ip_port} {code}"  # This is what phone scans
            print(json.dumps({"qr": pairing_string}))
            return

        # Check if ADB asks for manual code entry
        if "Enter pairing code" in output or "pairing code" in output.lower():
            print(json.dumps({"error": "Manual pairing code required. Enter code from device."}))
            return

        # fallback if nothing found
        print(json.dumps({"error": "Could not parse pairing info. Output: " + output}))
    except Exception as e:
        print(json.dumps({"error": str(e)}))

if __name__ == "__main__":
    main()
