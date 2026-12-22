package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode/utf8"
)

const (
	maxSkills        = 2000
	maxSkillBytes    = 512 << 10
	maxSnapshotBytes = 16 << 20
)

type skill struct {
	ID       string `json:"id"`
	Markdown string `json:"markdown"`
}

type snapshot struct {
	Version  int     `json:"version"`
	Revision string  `json:"revision"`
	Skills   []skill `json:"skills"`
	Folder   string  `json:"folder"`
}

func openApproved(path string, roots []*os.Root) (*os.File, error) {
	target, err := filepath.EvalSymlinks(path)
	if err != nil {
		return nil, err
	}
	for _, root := range roots {
		rel, err := filepath.Rel(root.Name(), target)
		if err == nil && filepath.IsLocal(rel) {
			return root.OpenFile(rel, os.O_RDONLY|syscall.O_NONBLOCK, 0)
		}
	}
	return nil, fmt.Errorf("path points outside the approved roots: %s", path)
}

func scan(folder string, extra []string) (snapshot, error) {
	primary, err := filepath.EvalSymlinks(folder)
	if err != nil {
		return snapshot{}, err
	}
	if primary != folder {
		return snapshot{}, fmt.Errorf("skill folder resolves to %s; configure the resolved path explicitly", primary)
	}
	var roots []*os.Root
	defer func() {
		for _, root := range roots {
			root.Close()
		}
	}()
	for _, path := range append([]string{primary}, extra...) {
		root, err := os.OpenRoot(path)
		if err != nil {
			return snapshot{}, err
		}
		roots = append(roots, root)
	}
	dir, err := roots[0].Open(".")
	if err != nil {
		return snapshot{}, err
	}
	defer dir.Close()
	skills := make([]skill, 0)
	total := 0
	for {
		entries, readErr := dir.ReadDir(128)
		for _, entry := range entries {
			if strings.HasPrefix(entry.Name(), ".") || (!entry.IsDir() && entry.Type()&os.ModeSymlink == 0) {
				continue
			}
			path := filepath.Join(folder, entry.Name())
			target, err := openApproved(path, roots)
			if err != nil {
				return snapshot{}, err
			}
			info, err := target.Stat()
			target.Close()
			if err != nil {
				return snapshot{}, err
			}
			if !info.IsDir() {
				continue
			}
			skillPath := filepath.Join(path, "SKILL.md")
			file, err := openApproved(skillPath, roots)
			if os.IsNotExist(err) {
				if _, statErr := os.Lstat(skillPath); os.IsNotExist(statErr) {
					continue
				}
			}
			if err != nil {
				return snapshot{}, err
			}
			data, err := readSkill(file)
			file.Close()
			if err != nil {
				return snapshot{}, fmt.Errorf("%s: %w", entry.Name(), err)
			}
			if !utf8.ValidString(entry.Name()) {
				return snapshot{}, fmt.Errorf("invalid UTF-8 skill directory name")
			}
			total += len(data)
			if len(skills) == maxSkills || total > maxSnapshotBytes {
				return snapshot{}, fmt.Errorf("skill library exceeds size limits")
			}
			skills = append(skills, skill{entry.Name(), string(data)})
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return snapshot{}, readErr
		}
	}
	sort.Slice(skills, func(i, j int) bool { return skills[i].ID < skills[j].ID })
	payload, err := json.Marshal(skills)
	if err != nil {
		return snapshot{}, err
	}
	if len(payload) > maxSnapshotBytes-1024 {
		return snapshot{}, fmt.Errorf("encoded skill library exceeds size limits")
	}
	label := folder
	if home, err := os.UserHomeDir(); err == nil {
		if rel, err := filepath.Rel(home, folder); err == nil && filepath.IsLocal(rel) {
			label = "~/" + rel
		}
	}
	hash := sha256.New()
	hash.Write([]byte(label))
	hash.Write([]byte{0})
	hash.Write(payload)
	return snapshot{1, fmt.Sprintf("%x", hash.Sum(nil)), skills, label}, nil
}

func readSkill(file *os.File) ([]byte, error) {
	info, err := file.Stat()
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("SKILL.md is not a regular file")
	}
	data, err := io.ReadAll(io.LimitReader(file, maxSkillBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > maxSkillBytes || !utf8.Valid(data) {
		return nil, fmt.Errorf("SKILL.md is too large or not UTF-8")
	}
	after, err := file.Stat()
	if err != nil {
		return nil, err
	}
	if after.Size() != info.Size() || !after.ModTime().Equal(info.ModTime()) || int64(len(data)) != after.Size() {
		return nil, fmt.Errorf("SKILL.md changed during scan")
	}
	return data, nil
}

type library struct {
	mu      sync.Mutex
	current snapshot
	state   string
	changed chan struct{}
}

func newLibrary() *library {
	return &library{state: "unavailable", changed: make(chan struct{})}
}

func (l *library) publish(s snapshot, err error) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	state := s.Revision
	if err != nil {
		state = "unavailable"
	} else {
		l.current = s
	}
	if l.state == state {
		return false
	}
	l.state = state
	close(l.changed)
	l.changed = make(chan struct{})
	return true
}

func (l *library) get() (snapshot, string, <-chan struct{}) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.current, l.state, l.changed
}

func (l *library) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/snapshot", func(w http.ResponseWriter, r *http.Request) {
		s, state, _ := l.get()
		w.Header().Set("Cache-Control", "no-store")
		if state == "unavailable" {
			http.Error(w, "source folder unavailable; check source helper logs", http.StatusServiceUnavailable)
			return
		}
		etag := `"` + s.Revision + `"`
		w.Header().Set("ETag", etag)
		if r.Header.Get("If-None-Match") == etag {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		controller := http.NewResponseController(w)
		_ = controller.SetWriteDeadline(time.Now().Add(20 * time.Second))
		_ = json.NewEncoder(w).Encode(s)
	})
	mux.HandleFunc("GET /v1/events", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-store")
		controller := http.NewResponseController(w)
		ticker := time.NewTicker(10 * time.Second)
		defer ticker.Stop()
		for {
			_, state, changed := l.get()
			_ = controller.SetWriteDeadline(time.Now().Add(5 * time.Second))
			if _, err := fmt.Fprintf(w, "data: %s\n\n", state); err != nil || controller.Flush() != nil {
				return
			}
			select {
			case <-r.Context().Done():
				return
			case <-changed:
			case <-ticker.C:
			}
		}
	})
	return mux
}

func main() {
	cfg, check, err := parseConfig(os.Args[1:], os.UserHomeDir)
	if err == flag.ErrHelp {
		return
	}
	if err != nil {
		log.Fatal(err)
	}
	if check {
		s, err := scan(cfg.Folder, cfg.AllowRoots)
		if err != nil {
			log.Fatal(err)
		}
		fmt.Printf("OK: %d skill(s) in %s\n", len(s.Skills), s.Folder)
		return
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	l := newLibrary()
	go func() {
		ticker := time.NewTicker(2 * time.Second)
		defer ticker.Stop()
		lastError := ""
		for {
			s, err := scan(cfg.Folder, cfg.AllowRoots)
			l.publish(s, err)
			if err != nil && err.Error() != lastError {
				log.Printf("scan failed: %v", err)
				lastError = err.Error()
			} else if err == nil && lastError != "" {
				log.Print("scan recovered")
				lastError = ""
			}
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
			}
		}
	}()
	server := &http.Server{
		Addr: cfg.Listen, Handler: l.handler(), ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout: 30 * time.Second, BaseContext: func(_ net.Listener) context.Context { return ctx },
	}
	go func() {
		<-ctx.Done()
		deadline, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(deadline)
	}()
	log.Printf("Grimoire source listening on %s for %s", cfg.Listen, cfg.Folder)
	if err := server.ListenAndServe(); err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
