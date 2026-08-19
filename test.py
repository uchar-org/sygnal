try:
    from test_driver.machine import QemuMachine
    machine: QemuMachine = machine
except:
    pass

machine.start()
machine.wait_for_unit("multi-user.target")
machine.succeed("uname -a")

machine.wait_for_unit("sygnal")
machine.succeed("systemctl status sygnal")
machine.succeed("echo sygnal is up")
machine.wait_for_open_port(8342)
machine.succeed("curl --fail http://localhost:8342/health")


