"""Sample one running macOS driver without opening Settings or touching its IPC port."""

import argparse
import ctypes as c
import os
import statistics
import subprocess
import time


DRIVER = "DialOSSDriver"


class Usage(c.Structure):
    # rusage_info_v0 in the macOS SDK's sys/resource.h
    _fields_ = [("uuid", c.c_uint8 * 16)] + [
        (name, c.c_uint64) for name in (
            "user", "system", "package_wakeups", "interrupt_wakeups", "pageins",
            "wired", "resident", "footprint", "start", "exit",
        )
    ]


def read(lib, pid):
    usage = Usage()
    if lib.proc_pid_rusage(pid, 0, c.byref(usage)) != 0:
        raise SystemExit(f"Unable to sample PID {pid}. {os.strerror(c.get_errno())}")
    return time.monotonic(), usage


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=60, help="seconds per sample")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--pid", type=int, help=f"defaults to the running {DRIVER}")
    args = parser.parse_args()
    if args.seconds < 1 or args.runs < 1:
        parser.error("Choose positive sample lengths and run counts.")
    pid = args.pid
    if pid is None:
        processes = subprocess.check_output(["ps", "-axo", "pid=,ucomm="], text=True)
        matches = [int(row[0]) for line in processes.splitlines()
                   if len(row := line.split()) == 2 and row[1] == DRIVER]
        if len(matches) != 1:
            parser.error(f"Found {len(matches)} instances of {DRIVER}. Specify one with --pid.")
        pid = matches[0]

    lib = c.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
    timebase = (c.c_uint32 * 2)()
    if lib.mach_timebase_info(c.byref(timebase)) != 0 or not timebase[1]:
        raise SystemExit("Unable to read the Mach timebase.")
    seconds_per_tick = timebase[0] / timebase[1] / 1e9
    print(f"PID {pid}, {args.runs} × {args.seconds} s. CPU is a percentage of one core.", flush=True)
    print("sample       CPU %     interrupt wakeups/s     physical MiB     RSS MiB")
    samples = []
    start, previous = read(lib, pid)
    for index in range(args.runs):
        time.sleep(args.seconds)
        end, current = read(lib, pid)
        if current.start != previous.start or current.exit:
            raise SystemExit("The process restarted or exited during the measurement.")
        duration = end - start
        cpu = current.user + current.system - previous.user - previous.system
        row = (100 * cpu * seconds_per_tick / duration,
               (current.interrupt_wakeups - previous.interrupt_wakeups) / duration,
               current.footprint / 2**20, current.resident / 2**20)
        samples.append(row)
        print(f"{index + 1:6} {row[0]:11.3f} {row[1]:23.2f} {row[2]:16.2f} {row[3]:11.2f}", flush=True)
        start, previous = end, current
    cpu, wakeups, footprint, rss = map(statistics.median, zip(*samples))
    print(f"median {cpu:11.3f} {wakeups:23.2f} {footprint:16.2f} {rss:11.2f}")


if __name__ == "__main__":
    main()
