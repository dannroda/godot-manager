//go:build !linux

package manager

import "os/exec"

func setKillOnParentExit(cmd *exec.Cmd) {}
