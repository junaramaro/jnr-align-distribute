module JNR
  module AlignDistribute
    # Plain number work along one axis. Knows nothing about SketchUp.
    # Every method returns an array of distances, one per item, in item order.
    module Engine
      Item = Struct.new(:entity, :lo, :hi) do
        def mid
          (lo + hi) / 2.0
        end

        def size
          hi - lo
        end

        def at(mode)
          case mode
          when 'lo' then lo
          when 'hi' then hi
          else mid
          end
        end
      end

      module_function

      def align(items, mode, target)
        items.map { |item| target.at(mode) - item.at(mode) }
      end

      # Brings items up to a plane, each on the side where it is now. mode: 'lo' the near side touches
      # it, 'hi' the far side, 'mid' the center. together: all move as far, as one block.
      def to_plane(items, mode, at, together)
        if together
          block = Item.new(nil, items.map(&:lo).min, items.map(&:hi).max)
          return Array.new(items.length, to_plane([block], mode, at, false)[0])
        end
        items.map do |item|
          side = item.mid >= at ? mode : { 'lo' => 'hi', 'hi' => 'lo' }.fetch(mode, mode)
          at - item.at(side)
        end
      end

      # Outermost two stay put. The rest get evenly spaced edges or centers.
      def distribute(items, mode)
        order = sorted(items, mode)
        first = items[order.first].at(mode)
        step = (items[order.last].at(mode) - first) / (items.length - 1)
        moves = Array.new(items.length, 0.0)
        order.each_with_index { |i, n| moves[i] = first + step * n - items[i].at(mode) }
        moves[order.last] = 0.0
        moves
      end

      # Outermost two stay put. The empty space between neighbors becomes equal.
      def equal_gaps(items)
        order = sorted(items, 'mid')
        moves = chain(items, order, even_gap(items))
        moves[order.last] = 0.0
        moves
      end

      # Negative when the objects do not fit between the outer two.
      def even_gap(items)
        order = sorted(items, 'mid')
        span = items[order.last].hi - items[order.first].lo
        (span - items.map(&:size).inject(:+)) / (items.length - 1)
      end

      # Sets an exact gap. The first item along the axis stays put.
      def fixed_gap(items, gap)
        chain(items, sorted(items, 'mid'), gap)
      end

      # Spreads items over from..to. inside: they stay clear of both ends, with the same space there
      # as between them, as between two walls. Otherwise the first and last sit at the ends.
      # An exact gap keeps the row centered inside, or starts it at from.
      def spread(items, mode, from, to, inside, gap = nil)
        return row(items, from, to, inside, gap) if %w[gaps exact].include?(mode)
        step = (to - from) / (items.length + (inside ? 1 : -1))
        moves = Array.new(items.length, 0.0)
        sorted(items, mode).each_with_index { |i, n| moves[i] = from + step * (n + (inside ? 1 : 0)) - items[i].at(mode) }
        moves
      end

      def row(items, from, to, inside, gap)
        order = sorted(items, 'mid')
        fitting = fitting_gap(items, from, to, inside)
        start = inside ? from + fitting : from
        start = (from + to - row_size(items, gap)) / 2.0 if inside && gap
        moves = chain(items, order, gap || fitting, start)
        moves[order.first] = start - items[order.first].lo
        moves
      end

      # Negative when they do not fit.
      def fitting_gap(items, from, to, inside)
        (to - from - items.map(&:size).inject(:+)) / (items.length + (inside ? 1 : -1))
      end

      def row_size(items, gap)
        items.map(&:size).inject(:+) + gap * (items.length - 1)
      end

      # start: where the first item will begin, when it moves too.
      def chain(items, order, gap, start = items[order.first].lo)
        moves = Array.new(items.length, 0.0)
        edge = start + items[order.first].size
        order.drop(1).each do |i|
          moves[i] = edge + gap - items[i].lo
          edge += gap + items[i].size
        end
        moves
      end

      def sorted(items, mode)
        (0...items.length).sort_by { |i| [items[i].at(mode), i] }
      end
    end
  end
end
