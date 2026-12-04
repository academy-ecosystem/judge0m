#!/usr/bin/env python3
"""Read-only inventory of a fresh dedicated Alpha 1 VM; no host approval implied."""
import argparse
import json
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import unittest

GIB = 1024 ** 3
PORTS = (2358, 2359, 5432, 6381)
PATHS = (
    '/opt/rinzler-qa-live', '/opt/rinzler-acceptance', '/etc/rinzler-acceptance',
    '/var/lib/rinzler-acceptance', '/var/lib/rinzler-acceptance-api',
    '/var/lib/rinzler-acceptance-worker', '/var/lib/rinzler-acceptance-redis',
    '/var/lib/isolate-acceptance', '/usr/local/etc/isolate',
    '/etc/systemd/system/rinzler-acceptance-api.service',
    '/etc/systemd/system/rinzler-acceptance-worker.service',
)
ACCOUNTS = ('rinzler-api', 'rinzler-worker', 'rinzler-redis')
UNITS = ('rinzler-acceptance-api.service', 'rinzler-acceptance-worker.service', 'isolate.service')
MANUAL = (
    'Confirm the VM is dedicated and has no shared production workload.',
    'Review provider CPU quotas, host trust, operating-system and runtime patches.',
    'Review host and provider firewall policy, Isolate privileges, mounts and cgroups.',
    'Review persistent storage and backup/restore arrangements.',
    'Approve provisioning explicitly; inventory PASS does not authorize installation.',
)

def run(*args, expected=(0,)):
    result = subprocess.run(args, capture_output=True, text=True, timeout=10)
    if result.returncode not in expected:
        raise RuntimeError('inventory command failed: ' + args[0])
    return result

def account_exists(name):
    try:
        pwd.getpwnam(name)
        return True
    except KeyError:
        return False

def inventory():
    if os.geteuid() != 0:
        raise RuntimeError('run the read-only inventory as root to inspect protected paths')
    os_info = {}
    for line in Path('/etc/os-release').read_text().splitlines():
        key, sep, value = line.partition('=')
        if sep:
            os_info[key] = value.strip('"')
    memory = {}
    for line in Path('/proc/meminfo').read_text().splitlines():
        key, sep, value = line.partition(':')
        if sep and key in ('MemTotal', 'MemAvailable'):
            memory[key] = int(value.split()[0]) * 1024
    vm = run('systemd-detect-virt', '--vm', expected=(0, 1))
    container = run('systemd-detect-virt', '--container', expected=(0, 1))
    units = {}
    for unit in UNITS:
        result = run('systemctl', 'show', '-p', 'LoadState', '--value', unit)
        units[unit] = result.stdout.strip()
    return {
        'os': os_info.get('ID'), 'version': os_info.get('VERSION_ID'),
        'arch': os.uname().machine, 'vm_detected': vm.returncode == 0,
        'container_detected': container.returncode == 0,
        'systemd_pid1': Path('/proc/1/comm').read_text().strip() == 'systemd',
        'cgroup_controllers': Path('/sys/fs/cgroup/cgroup.controllers').read_text().split(),
        'logical_cpus_available': len(os.sched_getaffinity(0)),
        'memory_total_bytes': memory['MemTotal'],
        'memory_available_bytes': memory['MemAvailable'],
        'free_bytes_opt': shutil.disk_usage('/opt').free,
        'free_bytes_var': shutil.disk_usage('/var').free,
        'occupied_ports': [port for port in PORTS if run('ss', '-H', '-ltn', 'sport', '=', ':' + str(port)).stdout.strip()],
        'existing_paths': [path for path in PATHS if os.path.lexists(path)],
        'existing_accounts': [name for name in ACCOUNTS if account_exists(name)],
        'unit_load_states': units,
    }

def evaluate(data):
    checks = {
        'ubuntu_24_04_amd64': (data['os'], data['version'], data['arch']) == ('ubuntu', '24.04', 'x86_64'),
        'vm_not_container': data['vm_detected'] and not data['container_detected'],
        'systemd_pid1': data['systemd_pid1'],
        'cgroup_v2_controllers': {'cpu', 'memory', 'pids'}.issubset(data['cgroup_controllers']),
        'proposed_cpu_minimum': data['logical_cpus_available'] >= 4,
        'proposed_ram_minimum': data['memory_total_bytes'] >= 7 * GIB and data['memory_available_bytes'] >= 5 * GIB,
        'proposed_free_disk_minimum': min(data['free_bytes_opt'], data['free_bytes_var']) >= 35 * GIB,
        'fresh_ports': not data['occupied_ports'],
        'fresh_paths': not data['existing_paths'],
        'fresh_accounts': not data['existing_accounts'],
        'fresh_units': set(data['unit_load_states']) == set(UNITS) and all(v == 'not-found' for v in data['unit_load_states'].values()),
    }
    return checks

class Tests(unittest.TestCase):
    def fixture(self):
        return dict(os='ubuntu', version='24.04', arch='x86_64', vm_detected=True,
                    container_detected=False, systemd_pid1=True, cgroup_controllers=['cpu','memory','pids'],
                    logical_cpus_available=4, memory_total_bytes=8*GIB, memory_available_bytes=6*GIB,
                    free_bytes_opt=40*GIB, free_bytes_var=40*GIB, occupied_ports=[], existing_paths=[],
                    existing_accounts=[], unit_load_states={unit:'not-found' for unit in UNITS})
    def test_candidate(self):
        self.assertTrue(all(evaluate(self.fixture()).values()))
    def test_reject_conflicts(self):
        for key,value in [('occupied_ports',[2358]),('existing_paths',['/opt/rinzler-qa-live']),
                          ('existing_accounts',['rinzler-worker']),('unit_load_states',{}),
                          ('container_detected',True),('vm_detected',False)]:
            data=self.fixture(); data[key]=value
            with self.subTest(key=key):
                self.assertFalse(all(evaluate(data).values()))
    def test_resource_and_platform_limits(self):
        for key,value in [('logical_cpus_available',2),('memory_total_bytes',4*GIB),
                          ('memory_available_bytes',3*GIB),('free_bytes_var',10*GIB),
                          ('version','26.04'),('cgroup_controllers',['cpu','memory'])]:
            data=self.fixture(); data[key]=value
            with self.subTest(key=key):
                self.assertFalse(all(evaluate(data).values()))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--self-test', action='store_true')
    args=parser.parse_args()
    if args.self_test:
        unittest.main(argv=[__file__])
        return
    try:
        data=inventory()
        checks=evaluate(data)
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as error:
        print(json.dumps({'inventory':'ERROR', 'reason':str(error), 'deployment_approved':False}, indent=2))
        raise SystemExit(2)
    passed=all(checks.values())
    print(json.dumps({'inventory':'PASS' if passed else 'BLOCKED', 'checks':checks,
                      'observations':data, 'manual_review_required':MANUAL,
                      'deployment_approved':False}, indent=2))
    raise SystemExit(0 if passed else 1)

if __name__ == '__main__':
    main()
