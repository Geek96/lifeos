/*
 * lifeos-dispatch 启动器：launchd 跑的是它，它再起 /usr/bin/python3 runner.py。
 *
 * 为什么要它：macOS 的 TCC 不让 launchd 任务读桌面（~/Desktop/SharedDocs）。
 * 给“完全磁盘访问权限”时，与其授权给系统 python（所有后台 python 脚本都跟着有权限），
 * 不如只授权给这个专用的小程序。它用 posix_spawn 起子进程（不是 exec），
 * 子进程的“责任进程”还是它，所以权限跟着它走（这一点是按 macOS 的责任进程机制推测，
 * 装好后用 tcc-check.sh 实测）。
 *
 * 编译：install.sh 会做；手动：cc -O2 -o lifeos-dispatch launcher.c
 */
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static pid_t child = 0;

static void forward(int sig) {
    if (child > 0) kill(child, sig);
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "用法：%s <程序> [参数...]\n", argv[0]);
        return 2;
    }
    signal(SIGTERM, forward);
    signal(SIGINT, forward);
    signal(SIGHUP, forward);
    int rc = posix_spawn(&child, argv[1], NULL, NULL, &argv[1], environ);
    if (rc != 0) {
        fprintf(stderr, "启动 %s 失败：%s\n", argv[1], strerror(rc));
        return 127;
    }
    int status = 0;
    while (waitpid(child, &status, 0) < 0) {
        /* 被信号打断就继续等 */
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return 128 + WTERMSIG(status);
}
