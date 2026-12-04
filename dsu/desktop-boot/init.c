#include <fcntl.h>
#include <linux/reboot.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    if (getpid() != 1) return 1;
    umask(022);
    if (access("/dev/fb0", F_OK) < 0) mknod("/dev/fb0", S_IFCHR | 0600, makedev(29, 0));
    pid_t worker = fork();
    if (worker == 0) {
        setsid();
        execl("/bin/dash", "dash", "/opt/k800/autostart.sh", (char *)0);
        _exit(127);
    }
    int action = LINUX_REBOOT_CMD_RESTART;
    int status;
    while (worker > 0) {
        pid_t child = waitpid(-1, &status, 0);
        if (child != worker && child >= 0) continue;
        if (child == worker && WIFEXITED(status) && WEXITSTATUS(status) == 10)
            action = LINUX_REBOOT_CMD_POWER_OFF;
        else if (child < 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0)
            sleep(25);
        break;
    }
    sync();
    syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, action, NULL);
    for (;;) pause();
}
