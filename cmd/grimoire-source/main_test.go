package main

import (
	"bufio"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func putSkill(t *testing.T, root, id, contents string) {
	t.Helper()
	dir := filepath.Join(root, id)
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "SKILL.md"), []byte(contents), 0600); err != nil {
		t.Fatal(err)
	}
}

func TestScanLifecycle(t *testing.T) {
	parent := t.TempDir()
	folder := filepath.Join(parent, "skills")
	if _, err := scan(folder, nil); err == nil {
		t.Fatal("missing folder looked empty")
	}
	putSkill(t, folder, "second", "second")
	putSkill(t, folder, "first", "first")
	before, err := scan(folder, nil)
	if err != nil || len(before.Skills) != 2 || before.Skills[0].ID != "first" {
		t.Fatalf("%+v %v", before, err)
	}
	putSkill(t, folder, "first", "edited")
	after, err := scan(folder, nil)
	if err != nil || after.Revision == before.Revision {
		t.Fatalf("edit was missed: %+v %v", after, err)
	}
	for _, id := range []string{"first", "second"} {
		if err := os.RemoveAll(filepath.Join(folder, id)); err != nil {
			t.Fatal(err)
		}
	}
	empty, err := scan(folder, nil)
	if err != nil || empty.Skills == nil || len(empty.Skills) != 0 {
		t.Fatalf("%+v %v", empty, err)
	}
}

func TestApprovedSymlinks(t *testing.T) {
	folder, extra := t.TempDir(), t.TempDir()
	putSkill(t, extra, "shared", "shared")
	if err := os.Symlink(filepath.Join(extra, "shared"), filepath.Join(folder, "linked")); err != nil {
		t.Fatal(err)
	}
	if _, err := scan(folder, nil); err == nil {
		t.Fatal("unapproved link was accepted")
	}
	s, err := scan(folder, []string{extra})
	if err != nil || len(s.Skills) != 1 || s.Skills[0] != (skill{"linked", "shared"}) {
		t.Fatalf("%+v %v", s, err)
	}
	if err := os.Remove(filepath.Join(extra, "shared", "SKILL.md")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(extra, "missing"), filepath.Join(extra, "shared", "SKILL.md")); err != nil {
		t.Fatal(err)
	}
	if _, err := scan(folder, []string{extra}); err == nil {
		t.Fatal("dangling markdown link looked like deletion")
	}
}

func TestSnapshotAndEventRecovery(t *testing.T) {
	l := newLibrary()
	srv := httptest.NewServer(l.handler())
	defer srv.Close()
	events, err := srv.Client().Get(srv.URL + "/v1/events")
	if err != nil {
		t.Fatal(err)
	}
	defer events.Body.Close()
	lines := bufio.NewReader(events.Body)
	expect := func(s string) {
		t.Helper()
		got, err := lines.ReadString('\n')
		if err != nil || got != "data: "+s+"\n" {
			t.Fatalf("event = %q, %v", got, err)
		}
		if _, err = lines.ReadString('\n'); err != nil {
			t.Fatal(err)
		}
	}
	status := func(etag string, want int) {
		t.Helper()
		req, err := http.NewRequest("GET", srv.URL+"/v1/snapshot", nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("If-None-Match", etag)
		resp, err := srv.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			t.Fatalf("status = %d, want %d", resp.StatusCode, want)
		}
	}
	expect("unavailable")
	data := snapshot{1, "abc", []skill{{"sample", "hello"}}, "~/.agents/skills"}
	l.publish(data, nil)
	expect("abc")
	status("", 200)
	status(`"abc"`, 304)
	l.publish(snapshot{}, errors.New("folder missing"))
	expect("unavailable")
	status(`"abc"`, 503)
	l.publish(data, nil)
	expect("abc")
	status(`"abc"`, 304)
}
