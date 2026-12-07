# Plan 3 spike: spaces, tabs, placed terminals

Live run against the desktop Herdr, throwaway space (folder `plan3-spike/space`) and `herdie-spike-*` terminals only. Baseline doc version 316 (8 spaces, 13 terminals); everything restored at the end.

## (a) New space
| Action | Observed |
|---|---|
| `hc run --label herdr.space=<new> --label herdr.tab=<new>` | Within 5 s Herdr had written the space (folder = cwd, id from label, pane `adopt:p:<terminal>`) into the `herdr-app` doc; terminal gained `where = "herdie / 1"`. No doc.set by us. |

## (b) New tab
| Action | Observed |
|---|---|
| `terminal.run` with the existing space label and a new `herdr.tab` | A second tab appeared in the space holding the terminal; `where = "herdie / 2"`. |

## (c) New terminal in a tab, and Restart
| Action | Observed |
|---|---|
| Run with existing space and tab labels | Added as a second pane in that tab (`where = "herdie / 1"`). |
| `terminal.kill` | `state: finished`, `reason: killed`. Name `herdie-spike-c` reused without error. |
| Same argv, cwd, labels again | New terminal landed as a new pane at the end of the tab; the finished one's pane was already gone from the doc (before `hc rm`). |
| `hc rm` old | `{"removed": ...}`; doc unchanged. |

## Shell I/O over `hc connect`
| Action | Observed |
|---|---|
| `terminal.send` text | Plain text, no `<hc` tag. Screen showed `echo herdie-$((40+2))` and `herdie-42`. `how = screen`, `complete = true`. |
| `terminal.send "sleep 30"` then `terminal.keys ctrl+c` | RPC returned in 0.14 s; screen showed `^C`, sleep stopped. |
| keys esc tab up down enter | All accepted. |
| `terminal.interrupt` on idle shell | `{"key":"ctrl+c","outcome":"unknown"}`. |
| `terminal.read lines:200` | `how = history`, 7 lines. |
| `terminal.label` | Returns the merged labels (`herdr.seen` plus the existing ones). |
| stale `doc.set` | error code -32000, `data.kind = "conflict"`, message `document "herdr-app" is at version 321, not 320`, hint `read doc.get and retry with its version`. |
| Terminal with no labels (`herdie-spike-io`) | Not in any pane tree (count 0); labels `{}`. Not adopted, so Task 17's unlabelled shell is safe. |

## Space names
Baseline doc: all `name` fields are empty. `where` prefix is not the folder name: the throwaway space with folder `space` got `herdie` (the git project name). Existing spaces showed e.g. folder `neel` with `where` prefix `acme-web`, folder `Dev` with `upglance`/`herdie`/`toolbox`. The `where` prefix tracks the desktop name; folder name does not.

## Verdicts
- (a) new space: labels
- (b) new tab: labels
- (c) new terminal in a tab: labels
- Restart: new terminal lands in new pane at end; rm removes the old pane: no (Herdr drops the finished terminal's pane itself)
- send over hc connect is plain text: yes
- keys accepted: esc tab up down enter ctrl+c (none rejected); ctrl+c latency: 0.14 s (RPC return)
- stale doc.set error kind: conflict
- space names: where prefix matches the desktop better than folder: yes

No later-task changes needed (key names fine, send untagged, `where` step stays in Task 4).

## Notes
- The cleanup `doc.py remove-space` ran after Herdr had already dropped the space (once its terminals were removed); it was a no-op write that bumped the doc version 322 to 323. Final doc spaces identical to baseline.
