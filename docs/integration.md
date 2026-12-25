# Using Align & Distribute from another extension

You often need nothing at all. **Align (JNR)** and **Distribute (JNR)** are on the
right-click menu of every group and component, whichever extension made it.

## Calling it

Check that it is installed first.

```ruby
if defined?(JNR::AlignDistribute::API_VERSION)
  JNR::AlignDistribute.start(:align, my_groups)   # opens the tool, or :distribute
end
```

To move things without the tool:

```ruby
align = JNR::AlignDistribute
align.align(groups, axis: :red, side: :low, to: key_group)
align.distribute(groups, axis: :green, by: :gaps)
align.space(groups, axis: :blue, gap: 600.mm)
```

| Argument | Values |
|---|---|
| `axis` | `:red`, `:green`, `:blue` (drawing axes) |
| `side` | `:low`, `:center`, `:high` |
| `to` | `:selection`, `:origin`, or a group or component |
| `by` | `:gaps`, `:low`, `:center`, `:high` |
| `commit` | `false` when you already have an operation open |

Only groups, components and images are moved this way. Loose faces and lines are ignored.

These never raise. They return `{ ok:, moved:, message: }`.

## Keeping an object from being moved

```ruby
JNR::AlignDistribute.guard('my_extension') do |entity, vector|
  'is fixed to its base.' if entity.get_attribute('MyExtension', 'fixed')
end
```

Return the end of a sentence that starts with the object's name, or `nil` to allow the move.

## How a move is decided

```mermaid
flowchart TD
  A[Object to move] --> B{Follows another object?}
  B -- yes --> C[Move that one instead]
  B -- no --> D{Locked, or refused by a guard?}
  C --> D
  D -- yes --> E[Leave it and say why]
  D -- no --> F[Move it, one undo step]
  F --> G{Keeps its own position settings?}
  G -- yes --> H[Update them in the same step]
  G -- no --> I([Done])
  H --> I
```

## Making your objects easy to align

1. Let the group's transformation be the only record of where it is. If you need a copy,
   read the transformation first on every rebuild.
2. A move by SketchUp or another extension should survive your next rebuild.
3. Join updates made by an observer to the step before:
   `model.start_operation(name, true, false, true)`.
4. Do not change the model from an observer. Start a short one-time timer instead.
5. In a tool's `onCancel`, reason 2 is an undo. Keep the tool open for it.
6. Check `valid?` before using an object you kept from an earlier event.
7. Store numbers as Float. A `Length` turns into text.
8. Do nothing heavy in `onMouseMove`, `draw`, `getExtents` or an observer.

## Objects it already knows

| Object | What happens |
|---|---|
| JNR Stair, open or with Tab | Its width, height or step depth changes |
| JNR Railing on a stair | Its offsets or end change. With Tab or on the wheel the stair moves, and its railings follow |
| Site Survey Tools contours | The toposolid moves, and its contours follow |
| Property lines, toposolids | Move, but are never turned, to keep their bearings |
| JNRAMRSU doors and windows | Slide within their wall |
| JNRAMRSU walls, floors, roofs, columns | Move, and their own settings are updated |
| JNRAMRSU rooms | Stay, since they follow their walls |

This is in `guards.rb` and `partners.rb`. It reads these attribute dictionaries, so renaming
one of them breaks it: `JNR_Railing`, `SiteSurveyTools`, `SweepcraftBIM`. Loose faces of
objects marked with `JNR_Stair`, `Sweepcraft` or `TextTypes` are left alone as well.
