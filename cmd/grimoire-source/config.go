package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
)

type config struct {
	Preset     string   `json:"preset"`
	Folder     string   `json:"folder"`
	Listen     string   `json:"listen"`
	AllowRoots []string `json:"allow_roots"`
}

func parseConfig(args []string, home func() (string, error)) (config, bool, error) {
	flags := flag.NewFlagSet("grimoire-source", flag.ContinueOnError)
	file := flags.String("config", "", "path to an optional JSON config file")
	check := flags.Bool("check", false, "check the configuration and scan once without serving")
	folder := flags.String("folder", "", "override with an absolute path to the skill folder")
	preset := flags.String("preset", "", "agents, claude, or codex")
	listen := flags.String("listen", "", "loopback address for Tailscale Serve")
	var roots []string
	flags.Func("allow-root", "absolute approved symlink root; repeat to replace configured roots", func(s string) error {
		roots = append(roots, s)
		return nil
	})
	if err := flags.Parse(args); err != nil {
		return config{}, false, err
	}
	if flags.NArg() > 0 {
		return config{}, false, fmt.Errorf("unexpected argument %q", flags.Arg(0))
	}
	cfg := config{Preset: "agents", Listen: "127.0.0.1:8734"}
	if *file != "" {
		if err := readConfig(&cfg, *file); err != nil {
			return config{}, false, fmt.Errorf("config %s: %w", *file, err)
		}
	}
	if *preset != "" {
		cfg.Preset = *preset
		cfg.Folder = ""
	}
	if *folder != "" {
		cfg.Folder = *folder
	}
	if *listen != "" {
		cfg.Listen = *listen
	}
	if roots != nil {
		cfg.AllowRoots = roots
	}
	switch cfg.Preset {
	case "agents", "codex", "claude":
	default:
		return config{}, false, fmt.Errorf("unknown preset %q", cfg.Preset)
	}
	if cfg.Folder == "" {
		dir, err := home()
		if err != nil {
			return config{}, false, err
		}
		cfg.Folder = filepath.Join(dir, "."+cfg.Preset, "skills")
	}
	if !filepath.IsAbs(cfg.Folder) {
		return config{}, false, fmt.Errorf("folder must be absolute")
	}
	cfg.Folder = filepath.Clean(cfg.Folder)
	for i, root := range cfg.AllowRoots {
		if !filepath.IsAbs(root) {
			return config{}, false, fmt.Errorf("allow-root must be absolute: %q", root)
		}
		cfg.AllowRoots[i] = filepath.Clean(root)
	}
	host, port, err := net.SplitHostPort(cfg.Listen)
	n, portErr := strconv.Atoi(port)
	if err != nil || host != "127.0.0.1" || portErr != nil || n < 1 || n > 65535 {
		return config{}, false, fmt.Errorf("listen must use 127.0.0.1 and a valid numeric port")
	}
	cfg.Listen = net.JoinHostPort(host, strconv.Itoa(n))
	return cfg, *check, nil
}

func readConfig(cfg *config, path string) error {
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	const limit = 64 << 10
	data, err := io.ReadAll(io.LimitReader(file, limit+1))
	if err != nil {
		return err
	}
	if len(data) > limit {
		return fmt.Errorf("file exceeds 64 KiB")
	}
	reader := json.NewDecoder(bytes.NewReader(data))
	reader.DisallowUnknownFields()
	var next *config = cfg
	if err := reader.Decode(&next); err != nil {
		return err
	}
	var extra any
	if next == nil || reader.Decode(&extra) != io.EOF {
		return fmt.Errorf("expected a single JSON object")
	}
	return nil
}
