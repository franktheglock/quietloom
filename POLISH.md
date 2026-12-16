# Polish notes (lead)

Things noticed while reviewing screenshots and play tests. Not bugs (those live in BUGS.md); these get
addressed in Milestone 8 unless picked up earlier.

- Flight camera zoom for the small starter ship is 0.75, which makes the ship look tiny on a 1600x900
  window. Try `PILOT_ZOOM_SMALL` around 1.0 (check `test_flight.gd` zoom expectations first).
- Arena nebula layer is a 1024 texture stretched over the whole screen and reads blurry; lower its
  alpha, or bake a higher-resolution / smoother cloud, or add a second finer detail layer.
- Ship paint: the starter ship was pirate red (paint index 2) because of a leftover default in
  `ExampleDesigns`; switched to 0 (player white-teal).
- HUD binding bar slots show only key + dot when no part is bound; when bound they should show the
  part's icon (`Art.icon(def_id)` or `Art.part_tex` crop).
