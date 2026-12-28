module JNR
  module AlignDistribute
    # The floating wheel. Knows how to draw itself and what is under the mouse, nothing else.
    # Sizes are in logical pixels and get multiplied by the display scale where SketchUp needs it.
    class Wheel
      # start and sweep are degrees, clockwise from the top.
      Segment = Struct.new(:id, :axis, :start, :sweep, :glyph, :title)
      Face = Struct.new(:title, :value, :hint)

      HUB = 42
      INNER = 47
      OUTER = 90
      PILL = [176, 24].freeze
      TARGET = [220, 0, 150].freeze # magenta, so it can not be taken for the red axis
      AXIS_COLORS = [[196, 40, 32], [34, 130, 52], [38, 86, 200], TARGET].freeze

      # Background, border and text of the words under the wheel.
      PLAIN = [[252, 252, 252, 240], [150, 150, 150], [40, 40, 40]].freeze
      BAD = [[253, 236, 234, 245], [178, 40, 32], [140, 25, 20]].freeze
      TIP = [[255, 248, 219, 245], [205, 170, 80], [70, 55, 15]].freeze

      class << self
        # Where the user last left it, shared by both tools until SketchUp closes.
        attr_accessor :place
      end

      attr_accessor :segments, :pills, :face, :message, :problem, :tip

      def initialize
        @segments = []
        @pills = []
      end

      def scale
        Sketchup.version.to_i >= 25 ? 1.0 : UI.scale_factor
      end

      # Beside the selection the first time, then wherever it was dragged.
      def center(view)
        place = Wheel.place || beside_selection(view)
        s = scale
        side = (OUTER + 6) * s
        below = side + (PILL[1] * 3 + 66) * s
        x = [[place[0], view.vpwidth - side].min, side].max
        y = [[place[1], view.vpheight - below].min, side].max
        [x, y]
      end

      def move_to(x, y)
        Wheel.place = [x, y]
      end

      # Returns :hub, [:segment, segment], [:pill, index] or nil.
      def hit(view, x, y)
        cx, cy = center(view)
        s = scale
        dx = (x - cx) / s
        dy = (y - cy) / s
        distance = Math.sqrt(dx * dx + dy * dy)
        return :hub if distance <= HUB
        if distance.between?(INNER - 5, OUTER)
          angle = Math.atan2(dx, -dy) * 180 / Math::PI
          found = @segments.find { |g| (angle - g.start) % 360 < g.sweep }
          return [:segment, found] if found
        end
        index = (0...@pills.length).find { |i| dx.abs <= PILL[0] / 2 && dy.between?(pill_top(i), pill_top(i) + PILL[1]) }
        index && [:pill, index]
      end

      def draw(view, hot)
        cx, cy = center(view)
        s = scale
        view.line_stipple = ''
        @segments.each { |g| draw_segment(view, cx, cy, s, g, hot == [:segment, g]) }
        draw_hub(view, cx, cy, s, hot == :hub)
        @pills.each_with_index { |text, i| draw_pill(view, cx, cy, s, text, i, hot == [:pill, i]) }
        # Close to the center when there is nothing in between.
        top = cy + (@segments.empty? && @pills.empty? ? HUB + 12 : pill_top(@pills.length) + 4) * s
        # What just happened comes first, then what to do next.
        if !@message.to_s.empty? then draw_message(view, cx, top, s, @message, @problem ? BAD : PLAIN)
        elsif !@tip.to_s.empty? then draw_message(view, cx, top, s, @tip, TIP)
        end
      end

      private

      def beside_selection(view)
        box = Geom::BoundingBox.new
        view.model.selection.each { |e| box.add(e.bounds) if e.respond_to?(:bounds) }
        # With nothing selected, at the side, out of the way of the model.
        return [view.vpwidth - (OUTER + 20) * scale, view.vpheight * 0.3] if box.empty?
        points = (0..7).map { |i| view.screen_coords(box.corner(i)) }
        [points.map { |p| p.x.to_f }.max + (OUTER + 30) * scale, points.map { |p| p.y.to_f }.inject(:+) / 8]
      end

      def pill_top(index)
        OUTER + 8 + index * (PILL[1] + 4)
      end

      def at(cx, cy, radius, degrees)
        a = degrees * Math::PI / 180
        Geom::Point3d.new(cx + radius * Math.sin(a), cy - radius * Math.cos(a), 0)
      end

      def disc(cx, cy, radius)
        (0...48).map { |i| at(cx, cy, radius, i * 7.5) }
      end

      def draw_segment(view, cx, cy, s, segment, hot)
        rgb = AXIS_COLORS[segment.axis]
        from = segment.start + 1.2
        sweep = segment.sweep - 2.4
        steps = [(sweep / 5).ceil, 2].max
        turns = (0..steps).map { |i| from + sweep * i / steps }
        inner = turns.map { |a| at(cx, cy, INNER * s, a) }
        outer = turns.map { |a| at(cx, cy, OUTER * s, a) }
        view.drawing_color = hot ? Sketchup::Color.new(*rgb) : Sketchup::Color.new(252, 252, 252, 240)
        view.draw2d(GL_QUAD_STRIP, inner.zip(outer).flatten)
        view.line_width = 1
        view.drawing_color = Sketchup::Color.new(*(hot ? rgb : [150, 150, 150]))
        view.draw2d(GL_LINE_LOOP, inner + outer.reverse)
        view.drawing_color = hot ? Sketchup::Color.new(255, 255, 255) : Sketchup::Color.new(*rgb)
        middle = at(cx, cy, (INNER + OUTER) / 2.0 * s, segment.start + segment.sweep / 2.0)
        draw_glyph(view, middle, s, segment)
      end

      # Rectangles on a 20 x 20 grid, drawn for red. Green and blue are turned so low is at the bottom.
      GLYPHS = {
        'align_lo' => [[2, 1, 2, 18], [5.5, 4, 12, 4.5], [5.5, 11.5, 8, 4.5]],
        'align_mid' => [[9, 1, 2, 18], [4, 4, 12, 4.5], [6, 11.5, 8, 4.5]],
        'align_hi' => [[16, 1, 2, 18], [2.5, 4, 12, 4.5], [6.5, 11.5, 8, 4.5]],
        'lo' => [[1, 1, 1.5, 18], [8, 1, 1.5, 18], [15, 1, 1.5, 18], [1, 6, 5, 8], [8, 6, 5, 8], [15, 6, 5, 8]],
        'mid' => [[2.25, 1, 1.5, 18], [9.25, 1, 1.5, 18], [16.25, 1, 1.5, 18], [0.5, 6, 5, 8], [7.5, 6, 5, 8], [14.5, 6, 5, 8]],
        'hi' => [[3.5, 1, 1.5, 18], [10.5, 1, 1.5, 18], [17.5, 1, 1.5, 18], [0, 6, 5, 8], [7, 6, 5, 8], [14, 6, 5, 8]],
        'gaps' => [[0, 4, 3.5, 12], [7, 4, 6, 12], [16.5, 4, 3.5, 12], [3.5, 9.4, 3.5, 1.2], [13, 9.4, 3.5, 1.2]],
        'exact' => [[2, 3, 4, 14], [14, 3, 4, 14], [6, 9.4, 8, 1.2], [8, 7, 1.2, 6], [10.8, 7, 1.2, 6]]
      }.freeze

      def draw_glyph(view, middle, s, segment)
        quads = GLYPHS[segment.glyph].flat_map do |x, y, w, h|
          [[x, y], [x + w, y], [x + w, y + h], [x, y + h]].map do |px, py|
            u = (px - 10) * s
            v = (py - 10) * s
            u, v = v, -u if [1, 2].include?(segment.axis)
            Geom::Point3d.new(middle.x + u, middle.y + v, 0)
          end
        end
        view.draw2d(GL_QUADS, quads)
      end

      def draw_hub(view, cx, cy, s, hot)
        view.drawing_color = hot ? Sketchup::Color.new(225, 234, 248) : Sketchup::Color.new(252, 252, 252, 245)
        view.draw2d(GL_POLYGON, disc(cx, cy, HUB * s))
        view.line_width = 1
        view.drawing_color = Sketchup::Color.new(120, 120, 120)
        view.draw2d(GL_LINE_LOOP, disc(cx, cy, HUB * s))
        text(view, cx, cy - 17 * s, @face.title, 12, [95, 95, 95])
        text(view, cx, cy, @face.value, 14, [25, 25, 25], true)
        text(view, cx, cy + 17 * s, @face.hint, 12, [95, 95, 95])
      end

      def draw_pill(view, cx, cy, s, label, index, hot)
        view.drawing_color = hot ? Sketchup::Color.new(225, 234, 248) : Sketchup::Color.new(252, 252, 252, 240)
        plate(view, cx, cy + pill_top(index) * s, PILL[0] * s, PILL[1] * s, [150, 150, 150])
        text(view, cx, cy + (pill_top(index) + PILL[1] / 2.0) * s, label, 12, [40, 40, 40])
      end

      # Long messages wrap, and the block stays inside the view.
      def draw_message(view, cx, top, s, words, colors)
        back, border, ink = colors
        lines = wrap(words, 38)
        width = lines.map { |l| text_width(view, l, 12) }.max + 16 * s
        x = [[cx, view.vpwidth - width / 2 - 4].min, width / 2 + 4].max
        view.drawing_color = Sketchup::Color.new(*back)
        plate(view, x, top, width, (lines.length * 17 + 8) * s, border)
        lines.each_with_index do |line, i|
          text(view, x, top + (12 + i * 17) * s, line, 12, ink)
        end
      end

      def wrap(string, limit)
        string.split(' ').each_with_object(['']) do |word, lines|
          if lines.last.empty? then lines[-1] = word
          elsif lines.last.length + word.length < limit then lines[-1] = "#{lines.last} #{word}"
          else lines << word
          end
        end
      end

      def plate(view, cx, top, width, height, border)
        half = width / 2.0
        points = [[cx - half, top], [cx + half, top], [cx + half, top + height], [cx - half, top + height]]
        points.map! { |x, y| Geom::Point3d.new(x, y, 0) }
        view.draw2d(GL_QUADS, points)
        view.line_width = 1
        view.drawing_color = Sketchup::Color.new(*border)
        view.draw2d(GL_LINE_LOOP, points)
      end

      def text(view, x, y, string, pixels, rgb, bold = false)
        return if string.to_s.empty?
        options = font(pixels).merge(bold: bold, color: Sketchup::Color.new(*rgb), align: TextAlignCenter)
        # Line boxes have equal room above and below, so half the height centers on every platform.
        height = view.text_bounds(ORIGIN, string, font(pixels).merge(bold: bold)).height
        view.draw_text(Geom::Point3d.new(x, y - height / 2.0, 0), string, options)
      end

      def text_width(view, string, pixels)
        view.text_bounds(ORIGIN, string, font(pixels)).width.to_f
      end

      # :size means points on Windows and pixels on Mac. SketchUp 2025 added one that means the same on both.
      def font(pixels)
        windows = Sketchup.platform == :platform_win
        name = windows ? 'Segoe UI' : 'Helvetica Neue'
        return { font: name, pixel_size: pixels } if Sketchup.version.to_i >= 25
        { font: name, size: windows ? (pixels * 0.75).round : pixels }
      end
    end
  end
end
