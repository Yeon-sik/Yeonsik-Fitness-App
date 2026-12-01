"""Run the isolated production-export fixture and collect both documents losslessly from an emulator."""
import argparse
import json
import subprocess
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial")
    parser.add_argument("--package", default="com.yeonsik.fitnessapp")
    args = parser.parse_args()

    def adb(*command):
        return subprocess.check_output(["adb", "-s", args.serial, *command])

    if adb("shell", "getprop", "ro.kernel.qemu").strip() != b"1":
        raise SystemExit("The export fixture requires an emulator")
    suite = "com.yeonsik.fitnessapp.feature.workout.data.AndroidWorkoutExportFixtureTest"
    result = adb("shell", "am", "instrument", "-w", "-e", "class", suite,
                 args.package + ".test/androidx.test.runner.AndroidJUnitRunner").decode("utf-8")
    if "OK (1 test)" not in result:
        raise RuntimeError(result)
    directory = Path("build/parity")
    directory.mkdir(parents=True, exist_ok=True)
    for filename, expected_format in (("android-workout-transfer-v2.json", "yeonsik.workout-transfer"),
                                      ("android-workout-backup.json", "fitness-os.local-backup")):
        raw = adb("exec-out", "run-as", args.package, "cat", "cache/ios-workout-export/" + filename)
        if json.loads(raw)["format"] != expected_format:
            raise ValueError(f"Unexpected export format in {filename}")
        (directory / filename).write_bytes(raw)
        print(f"Collected {filename} ({len(raw)} bytes)")


if __name__ == "__main__":
    main()
