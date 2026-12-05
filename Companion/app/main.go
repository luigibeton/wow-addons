// Questbond Launcher (default: icon in the notification area / menu bar;
// -console: console window with a status line; -once: one sync for scripts and tests):
// lets friends see each other's Questbond progress even if
// they are never online at the same time. Runs next to WoW (Forever), uploads your own
// characters after logout or /reload and writes your friends' states into the small addon
// QuestbondData, which Questbond reads at the next login or /reload.
package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"time"
)

const Version = "0.8.16"

// DefaultServer is the deployed Cloudflare Worker (gruppenstand-sync).
var DefaultServer = "https://gruppenstand-sync.baeblade.workers.dev"

type Config struct {
	Server string `json:"server"`
	Code   string `json:"code"`
	WoW    string `json:"wow"`
	// Autostart: nil = not decided yet (tray mode turns it on at the first start).
	Autostart *bool `json:"autostart,omitempty"`
	// AutoUpdate: update installed addons by themselves (nil = on).
	AutoUpdate *bool `json:"autoUpdate,omitempty"`
	// KnownAddons: catalog addons the user has seen in the window. A catalog addon not in
	// it is shown as "new" (nil = nothing seen yet: the first catalog is the baseline).
	KnownAddons []string `json:"knownAddons,omitempty"`
	// AnnouncedAddons: new catalog addons already announced with a notification (once each).
	AnnouncedAddons []string `json:"announcedAddons,omitempty"`
	// AddonsInit: set by 0.7.0-0.7.1 after their first start (which installed everything); only
	// read so that an updated launcher does not open its window like at a first start.
	AddonsInit bool `json:"addonsInit,omitempty"`
	// Device: random id of this installation, made at the first feedback (rate limit per device).
	Device string `json:"device,omitempty"`
	// FeedbackServer: the feedback worker ("" = DefaultFeedbackServer).
	FeedbackServer string `json:"feedbackServer,omitempty"`
	// FeedbackSent: numbers of the own reports (newest 20) for follow-up questions
	// (feedback_questions.go); only number, kind, addon and time, never the content.
	FeedbackSent []SentFeedback `json:"feedbackSent,omitempty"`
}

func (c Config) feedbackServer() string {
	if c.FeedbackServer != "" {
		return c.FeedbackServer
	}
	return DefaultFeedbackServer
}

func (c Config) autoUpdate() bool { return c.AutoUpdate == nil || *c.AutoUpdate }

func configPath(flagPath string) string {
	if flagPath != "" {
		return flagPath
	}
	if exe, err := os.Executable(); err == nil {
		// Portable mode: a config next to the exe wins.
		dir := filepath.Dir(exe)
		p := filepath.Join(dir, "questbond-config.json")
		migrateConfig(filepath.Join(dir, "hearthbound-config.json"), p)
		migrateConfig(filepath.Join(dir, "gruppenstand-config.json"), p)
		if _, err := os.Stat(p); err == nil {
			return p
		}
	}
	dir, err := os.UserConfigDir()
	if err != nil {
		dir = "."
	}
	p := filepath.Join(dir, "Questbond", "config.json")
	migrateConfig(filepath.Join(dir, "Hearthbound", "config.json"), p)  // name 0.4.x
	migrateConfig(filepath.Join(dir, "GruppenStand", "config.json"), p) // name up to 0.3.1
	return p
}

// migrateConfig copies the config of an old app name (Hearthbound, GruppenStand) once, so the
// group code, the WoW folder and the autostart choice carry over. The old file stays.
func migrateConfig(oldPath, newPath string) bool {
	if _, err := os.Stat(newPath); err == nil {
		return false
	}
	b, err := os.ReadFile(oldPath)
	if err != nil {
		return false
	}
	var c Config
	if json.Unmarshal(b, &c) != nil {
		return false
	}
	return saveConfig(newPath, c) == nil
}

func loadConfig(path string) Config {
	var c Config
	if b, err := os.ReadFile(path); err == nil {
		_ = json.Unmarshal(b, &c)
	}
	return c
}

func saveConfig(path string, c Config) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	b, _ := json.MarshalIndent(c, "", "  ")
	return os.WriteFile(path, b, 0o600)
}

var stdin = bufio.NewReader(os.Stdin)

func ask(prompt string) string {
	fmt.Print(prompt)
	line, err := stdin.ReadString('\n')
	if err != nil && line == "" {
		return ""
	}
	return strings.TrimSpace(line)
}

func fail(interactive bool, err error) {
	fmt.Fprintln(os.Stderr, "\nFehler / error:", err)
	if interactive {
		ask("Enter zum Beenden (press Enter to exit) ")
	}
	os.Exit(1)
}

func main() {
	var (
		cfgFlag  = flag.String("config", "", "Pfad der Konfigurationsdatei")
		wowFlag  = flag.String("wow", "", `WoW-Forever-Ordner, z. B. D:\Games\World of Warcraft\_forever_`)
		srvFlag  = flag.String("server", "", "Server-URL")
		codeFlag = flag.String("code", "", "Gruppencode setzen")
		once     = flag.Bool("once", false, "nur einmal abgleichen und beenden")
		every    = flag.Duration("every", 5*time.Minute, "Abstand der Abfragen")
		newCode  = flag.Bool("newcode", false, "neuen Gruppencode erzeugen und anzeigen")
		showCode = flag.Bool("showcode", false, "Gruppencode anzeigen")
		console  = flag.Bool("console", false, "im Konsolenfenster statt im Infobereich laufen")
		update   = flag.Bool("update", false, "mit -once: Addons aus dem neuesten Release installieren/aktualisieren")
		relAPI   = flag.String("release-api", DefaultReleaseAPI, "GitHub-API-URL des neuesten Release")
		serve    = flag.String("serve", "", "nur die Launcher-Seite auf dieser Adresse (z. B. 127.0.0.1:8765), ohne Infobereich")
		token    = flag.String("token", "", "mit -serve: fester Zugangsschlüssel (Tests, Screenshots)")
		fbSrv    = flag.String("feedback-server", "", "URL des Feedback-Servers (Tests)")
	)
	flag.Parse()
	interactive := !*once
	tray := !*once && !*console && !*showCode && *serve == ""
	if !tray {
		fmt.Printf("Questbond Launcher %s\n", Version)
	}

	path := configPath(*cfgFlag)
	cfg := loadConfig(path)
	dirty := false
	if *srvFlag != "" {
		cfg.Server, dirty = *srvFlag, true
	}
	if cfg.Server == "" {
		cfg.Server, dirty = DefaultServer, true
	}
	if *codeFlag != "" {
		cfg.Code, dirty = *codeFlag, true
	}
	if *fbSrv != "" {
		cfg.FeedbackServer, dirty = *fbSrv, true
	}
	if *newCode {
		cfg.Code, dirty = NewGroupCode(), true
		fmt.Println("Neuer Gruppencode (new group code):", cfg.Code)
	}
	if *wowFlag != "" {
		cfg.WoW, dirty = NormalizeWoWDir(*wowFlag), true
	}
	if *serve != "" {
		serveMain(path, cfg, *serve, *relAPI, *token)
		return
	}
	if tray {
		trayMain(path, cfg, *every, *relAPI) // asks for missing code / folder itself, saves the config
		return
	}

	// Group code: enter once, or create one and share it.
	for cfg.Code == "" || func() bool { _, err := ParseGroupCode(cfg.Code); return err != nil }() {
		if !interactive {
			fail(false, errors.New("kein Gruppencode (no group code): -code GS-…"))
		}
		fmt.Println("\nGruppencode eingeben, den dir ein Freund geschickt hat.")
		fmt.Println("Oder nur Enter drücken: dann wird ein neuer Code erzeugt, den du an deine Freunde schickst.")
		fmt.Println("(Enter the group code a friend sent you, or just press Enter to create a new one to share.)")
		in := ask("Gruppencode / group code: ")
		if in == "" {
			cfg.Code = NewGroupCode()
			fmt.Println("\nNeuer Gruppencode (new group code):\n\n    " + cfg.Code + "\n")
			fmt.Println("Schick diesen Code nur an deine Freunde aus der Gruppe. Wer ihn hat, sieht eure Stände.")
			fmt.Println("(Share it only with your group. Whoever has it can see your progress.)")
		} else if _, err := ParseGroupCode(in); err != nil {
			fmt.Println(err)
			continue
		} else {
			cfg.Code = in
		}
		dirty = true
	}
	if *showCode {
		fmt.Println("Gruppencode (group code):", cfg.Code)
	}

	// WoW folder: saved, owner default, registry, common folders, else ask once.
	if !IsWoWDir(cfg.WoW) {
		found := FindWoW()
		for found == "" {
			if !interactive {
				fail(false, errors.New("WoW-Forever-Ordner nicht gefunden (not found): -wow <Pfad>"))
			}
			in := NormalizeWoWDir(ask("\nWoW-Forever-Ordner nicht gefunden. Bitte Pfad eingeben\n" +
				`(WoW Forever folder not found, please enter it), z. B. D:\Games\World of Warcraft\_forever_` + "\n> "))
			if IsWoWDir(in) {
				found = in
			} else if in != "" {
				fmt.Println("Dort gibt es kein WTF oder Interface (no WTF/Interface folder there).")
			}
		}
		cfg.WoW, dirty = found, true
	}
	if dirty {
		if err := saveConfig(path, cfg); err != nil {
			fmt.Println("Konfiguration nicht gespeichert (config not saved):", err)
		}
	}

	g, err := NewGroup(cfg.Code)
	if err != nil {
		fail(interactive, err)
	}
	e := NewEngine(cfg.Server, cfg.WoW, g)
	fmt.Println("WoW:", cfg.WoW)
	fmt.Println("Konfiguration:", path)

	if *once {
		e.Log = func(s string) { fmt.Println(s) }
		if *update {
			u := NewUpdater(*relAPI, cfg.WoW, "")
			u.Log = e.Log
			r, err := u.Latest()
			if err != nil {
				fail(false, err)
			}
			c, err := u.Catalog(r)
			if err != nil {
				fail(false, err)
			}
			done, err := u.AutoUpdate(c, true)
			fmt.Printf("Release %s, installiert: %v\n", r.Tag, done)
			if err != nil {
				fail(false, err)
			}
		}
		e.SavedVariablesChanged(0)
		if err := e.Cycle(); err != nil {
			fail(false, err)
		}
		fmt.Printf("fertig: eigene %v, Freunde %v\n", e.Own, e.Friends)
		return
	}
	run(e, *every)
}

// run: watch the SavedVariables (written at logout and /reload), poll the group regularly,
// keep one status line at the bottom.
func run(e *Engine, every time.Duration) {
	status := ""
	e.Log = func(s string) {
		fmt.Printf("\r%s\r%s  %s\n", strings.Repeat(" ", len(status)), time.Now().Format("15:04"), s)
		if status != "" {
			fmt.Print(status)
		}
	}
	draw := func(next time.Time) {
		line := fmt.Sprintf("[%s] eigene: %d, Freunde: %d, nächster Abgleich %s",
			stamp(e.LastSync), len(e.Own), len(e.Friends), next.Format("15:04"))
		if e.LastErr != "" {
			line += " | FEHLER: " + e.LastErr
		}
		line += " | Strg+C beendet"
		pad := len(status) - len(line)
		status = line
		fmt.Print("\r" + line + strings.Repeat(" ", max(pad, 0)))
	}
	fmt.Println("Läuft. Lass das Fenster offen, während du spielst (keep this window open while playing).")

	e.SavedVariablesChanged(0)
	if err := e.Cycle(); err != nil {
		e.Log("Abgleich fehlgeschlagen: " + err.Error())
	} else {
		e.Log(fmt.Sprintf("Abgleich ok. Eigene Charaktere: %s. Freunde: %s.", list(e.Own), list(e.Friends)))
	}
	next := time.Now().Add(every)
	draw(next)

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt)
	tick := time.NewTicker(3 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-stop:
			fmt.Println("\nBeendet.")
			return
		case <-tick.C:
			due := time.Now().After(next)
			if e.SavedVariablesChanged(2 * time.Second) {
				e.Log("SavedVariables geändert (Logout oder /reload), lade hoch …")
				due = true
			}
			if due {
				if err := e.Cycle(); err != nil {
					e.Log("Abgleich fehlgeschlagen: " + err.Error())
					next = time.Now().Add(min(every, time.Minute))
				} else {
					next = time.Now().Add(every)
				}
			}
			draw(next)
		}
	}
}

func stamp(t time.Time) string {
	if t.IsZero() {
		return "--:--"
	}
	return t.Format("15:04")
}

func list(s []string) string {
	if len(s) == 0 {
		return "keine"
	}
	return strings.Join(s, ", ")
}
