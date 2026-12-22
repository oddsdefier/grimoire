package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestConfigDefaultsAndOverrides(t *testing.T) {
	home := func() (string, error) { return "/home/test", nil }
	cfg, check, err := parseConfig(nil, home)
	if err != nil || check || cfg.Folder != "/home/test/.agents/skills" || cfg.Listen != "127.0.0.1:8734" {
		t.Fatalf("defaults: %+v, check=%t, %v", cfg, check, err)
	}
	file := filepath.Join(t.TempDir(), "grimoire.json")
	data := `{"preset":"claude","folder":"/srv/skills","listen":"127.0.0.1:9000","allow_roots":["/srv/ready"]}`
	if err := os.WriteFile(file, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	cfg, check, err = parseConfig([]string{"-config", file, "-check"}, home)
	if err != nil || !check || cfg.Folder != "/srv/skills" || cfg.Listen != "127.0.0.1:9000" ||
		len(cfg.AllowRoots) != 1 || cfg.AllowRoots[0] != "/srv/ready" {
		t.Fatalf("file: %+v, check=%t, %v", cfg, check, err)
	}
	cfg, _, err = parseConfig([]string{"-config", file, "-preset", "codex", "-allow-root", "/srv/shared"}, home)
	if err != nil || cfg.Folder != "/home/test/.codex/skills" || len(cfg.AllowRoots) != 1 ||
		cfg.AllowRoots[0] != "/srv/shared" {
		t.Fatalf("overrides: %+v, %v", cfg, err)
	}
}

func TestConfigRejectsInvalidValues(t *testing.T) {
	for _, args := range [][]string{
		{"-listen", "0.0.0.0:8734"},
		{"-listen", "127.0.0.1:0"},
		{"-listen", "127.0.0.1:serve"},
		{"-folder", "relative"},
		{"-allow-root", "relative"},
		{"-preset", "unknown"},
	} {
		if _, _, err := parseConfig(args, os.UserHomeDir); err == nil {
			t.Fatalf("accepted %v", args)
		}
	}
	for _, data := range []string{`{"typo":"x"}`, `null`, `{} {}`, strings.Repeat(" ", 65537)} {
		file := filepath.Join(t.TempDir(), "invalid.json")
		if err := os.WriteFile(file, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		if _, _, err := parseConfig([]string{"-config", file}, os.UserHomeDir); err == nil {
			t.Fatal("accepted an invalid config file")
		}
	}
}
