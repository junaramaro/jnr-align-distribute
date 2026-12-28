# JNR Align & Distribute for SketchUp

Click a face, then click what should line up with it. Works like the Align tool in
Revit, with a small wheel for lining up sides and centers and for even spacing.

![A cabinet face picked as the reference, a second cabinet under the mouse, and an outline showing where it will land](docs/images/align-faces.png)

## What it does

- **Align** lines up faces, lines, endpoints, guides, section planes and object
  centers.
- **Distribute** spaces objects evenly, or by a gap you type.
- **You see it first.** An orange outline shows where things will land before you click.
- **Groups and components move whole.** Loose faces and lines stretch what they are
  joined to, like pulling the end of a wall.
- **One Undo** reverses each step.

There are two toolbar buttons. If you don't see them, turn on
**View > Toolbars > JNR Align & Distribute**.

New to it? A yellow note under the wheel always names the next step, such as "Click 1 more
object". Every step is one Undo, so feel free to try things. Turn the notes off with a
right-click, **Show tips**.

The wheel starts simple, with two ways to align and two ways to space. For everything below,
right-click while a tool is on and choose **Show all options**.

![Four states of the wheel, each with a yellow note that names the next step](docs/images/wheel-tips.png)

## Align

```mermaid
flowchart LR
  A([Click Align]) --> B[Click the reference<br/>it stays put]
  B --> C[Point at something<br/>see the preview]
  C --> D[Click to line it up]
  D --> C
  C -- Esc --> B
  B -- Esc --> E([Done])
```

### Centers

Press **Tab** while pointing at an object to step through what you can pick there, and
**Shift+Tab** to go back.

```mermaid
flowchart LR
  F[Face] --> L[Center L/R] --> M[Center F/B] --> N[Center T/B] --> F
```

On an edge, Tab also offers the line itself, the face on its other side and the nearest
endpoint. After you pick a center, the next object offers its matching center first.

![The center of a table picked as the reference and the matching center of a cabinet, both drawn through the objects](docs/images/align-centers.png)

### Objects at an angle

An object that is not parallel to the reference is turned to match. It stays upright.

![A desk at an angle, with an outline showing it turned flush against a wall](docs/images/align-angled.png)

### Loose faces at an angle

A loose (exploded) face or line that is not parallel to the reference is extended to meet
it, like a wall top meeting a sloped roof. Its corners slide along the sides, so the sides
stay flat. A loose face joined to nothing is turned instead.

```mermaid
flowchart TD
  A[Loose face at an angle] --> B{Joined to anything?}
  B -- no --> C[Turn it, staying upright]
  B -- yes --> D{Can every corner slide<br/>without bending a side?}
  D -- yes --> E[Extend the sides to the reference]
  D -- no --> F[Leave it and say why]
```

It is refused when it would bend a face beside it, turn the shape inside out, or when the
sides run almost along the reference and would hardly ever meet it. Take care when:

- other rooms or walls share its corners, because they are stretched too
- doors, windows or other groups sit in the sides, because they do not follow
- the angle is shallow, because corners can end up far away: check the outline first
- a side has a texture or a round edge, because it may need fixing afterwards

### The wheel

Press Tab over empty space to change what you align to. All but the first use the wheel.
The last three, and the buttons under the wheel, need **Show all options**.

![The wheel with its segments: red for left, center and right, green for front, center and back, blue for bottom, middle and top](docs/images/wheel-diagram.png)

| Align to | What stays put |
|---|---|
| Click to align | The face or line you click first |
| Line up selected | The outer edges of everything selected |
| Picked face | A face or level line you click once, for the whole selection |
| Key object | One object you pick |
| Axes origin | The origin of the drawing axes |

![Three boxes with the magenta selection box and the preview of Align Front](docs/images/align-selection.png)

![A box tinted magenta as the key object, and two others previewed at its height](docs/images/align-key-object.png)

### Faces and lines with the wheel

- **A whole selection to one face.** Choose **Picked face**, click a wall, floor or line, then
  click the near side to make everything touch it, or the center or far side. Each object
  goes up to it, or all move together and keep their spacing.
- **Red, green and blue along an angled wall.** Set the **Axes** button under the wheel to
  **Picked face** and click the wall. Red then runs along it and green goes through it. This
  works for Distribute too.

![Three cabinets in front of a wall outlined in magenta, and orange outlines showing each of them against it](docs/images/align-picked-face.png)

![Red, green and blue axes on an angled wall, and four cabinets along it with an outline showing equal gaps](docs/images/distribute-picked-axes.png)

```mermaid
flowchart LR
  A[Click a face or line] --> B{What for?}
  B -- Align to: Picked face --> C[The whole selection<br/>lines up with it]
  B -- Axes: Picked face --> D[Red, green and blue<br/>follow it]
  D --> E[Align or Distribute<br/>along an angled wall]
```

## Distribute

Select three or more objects (two are enough for an exact gap), pick a spacing with Tab,
then click the red, green or blue part of the wheel. Low edges, centers and high edges need
**Show all options**.

![Six rows of boxes: before, equal gaps, exact gap, low edges, centers and high edges](docs/images/distribute-diagram.png)

For an exact gap, type a length such as `600mm`. Type another one right after to adjust
it. Zero makes objects touch, and a negative length overlaps them.

![Four boxes with an outline showing the second and third moved so the gaps are equal](docs/images/distribute-gaps.png)

### Between two faces, or along a line

The **Between** button under the wheel changes what your objects are spread over:

| Between | What happens |
|---|---|
| Outer objects | The outer two stay, the rest go between them |
| Two faces | Click two parallel faces, such as two walls. The space to each wall equals the space between objects |
| Ends of a line | Click a line or edge at any angle, even sloped. Objects are spread from end to end |

![Three cabinets between two walls outlined in magenta, and orange outlines with the same gap between them and to both walls](docs/images/distribute-between-faces.png)

![A magenta line on the floor and four cabinets beside it, with orange outlines spread from one end of the line to the other](docs/images/distribute-along-line.png)

Objects only move in that one direction, so they are not pulled onto the line.

## Install

1. Download [jnr_align_1.13.0.rbz](https://github.com/junaramaro/jnr-align-distribute/raw/main/dist/jnr_align_1.13.0.rbz).
2. In SketchUp, open **Extension Manager > Install Extension** and choose the file.
3. Restart SketchUp and open **Extensions > JNR Align & Distribute**.

The extension is not signed. If it does not load, change the loading policy with the gear
icon in Extension Manager. **About JNR Align & Distribute** in the same menu shows the
version you are using, and **Help** opens the built-in guide.

To update later, choose **Extensions > JNR Align & Distribute > Update from file** and pick
the new `.rbz`.

Needs SketchUp 2020 or newer.

## Good to know

- Rotated objects are measured by their real edges, not by the box around them.
- Every command also works on loose (exploded) faces and lines. Loose pieces that touch
  count as one object. Select a whole loose shape and it moves whole. Select one face of it
  and the shape stretches. In the wheel and Distribute, double-click a loose face to take
  its whole shape.
- To stretch a face inside a group, open the group first.
- Locked objects stay where they are, and you are told why.
- A move that would flatten a shape or turn it inside out is refused.
- Nothing stays locked together afterwards. SketchUp has no constraints for that.
- For very large objects the preview is skipped, and measuring happens when you click.
- Every wheel command is also a menu item, so you can give it a keyboard shortcut in
  SketchUp's preferences.
- Tested in SketchUp Pro 2020 on Windows. Version 1.7.0 also passed in 2024. Mac is
  untested so far.

It also works with JNR Stair, JNR Railing, Site Survey Tools and JNRAMRSU. For example, a
door slides within its wall. Stairs, ramps and railings are drawn from settings, so Align
changes the setting and lets their own extension draw them again:

```mermaid
flowchart LR
  A[Click a stair, ramp<br/>or railing] --> B{What is it?}
  B -- closed stair or ramp --> C[Moves whole]
  C -- Tab --> D[Width, top or bottom,<br/>start or end]
  B -- open stair or ramp --> D
  B -- railing on a stair --> E[Side, height or end]
  E -- Tab --> C
```

## For developers

Other extensions can call Align or keep their objects from being moved. See
[docs/integration.md](docs/integration.md).

In the Ruby Console:

```ruby
JNR::AlignDistribute::Tests.run  # removes what it builds
```

Use a throwaway file for that, not a model you care about.

```mermaid
flowchart TD
  main[main.rb<br/>menu and toolbar] --> tools[tools.rb<br/>Align and Distribute tools]
  tools --> wheel[wheel.rb<br/>the wheel]
  tools --> faces[faces.rb<br/>faces, lines and centers]
  tools --> commands[commands.rb<br/>plans the moves, one undo step]
  api[api.rb<br/>for other extensions] --> commands
  faces --> commands
  commands --> extents[extents.rb<br/>measures objects]
  commands --> engine[engine.rb<br/>spacing math]
  commands --> guards[guards.rb and partners.rb<br/>other extensions' objects]
```

To build the installer, zip `jnr_align.rb` and the `jnr_align` folder together and rename
the file to `.rbz`.

## License

Apache License 2.0. See [LICENSE](LICENSE).

Not affiliated with Autodesk or Trimble. Revit is a trademark of Autodesk, and SketchUp of
Trimble.
