module JNR
  module AlignDistribute
    # Loose faces and edges that hang together, treated as one object by the wheel and Distribute.
    # Works like SketchUp's Move: what is selected moves, and what it is joined to stretches.
    # A whole selected shape therefore moves whole.
    class Shape
      # More lines than this are previewed as a box.
      MOST_LINES = 2000

      attr_reader :entities

      def self.loose?(entity)
        entity.is_a?(Sketchup::Face) || entity.is_a?(Sketchup::Edge)
      end

      # One shape for each set of entities that share corners.
      def self.split(entities)
        shapes = []
        waiting = entities.each_with_object({}) { |e, all| all[e] = true }
        at = Hash.new { |all, vertex| all[vertex] = [] }
        entities.each { |e| e.vertices.each { |v| at[v] << e } }
        entities.each do |first|
          next unless waiting.delete(first)
          found = [first]
          found.each do |e|
            e.vertices.each do |v|
              # Every corner is looked at once, so large shapes stay quick.
              (at.delete(v) || []).each { |other| found << other if waiting.delete(other) }
            end
          end
          shapes << new(found)
        end
        shapes
      end

      # Groups and components as they are, loose faces and edges as shapes.
      def self.gather(entities, except = nil)
        all = entities.to_a
        loose = all.select { |e| loose?(e) }
        loose -= except.entities if except.is_a?(Shape)
        all.select { |e| Commands.movable?(e) } + split(loose)
      end

      def initialize(entities)
        @entities = entities
      end

      def valid?
        @entities.all?(&:valid?)
      end

      def model
        @entities.first.model
      end

      def parent
        @entities.first.parent
      end

      def name
        return 'Loose shape' if @entities.length > 1
        @entities.first.is_a?(Sketchup::Face) ? 'Loose face' : 'Loose line'
      end

      # Asked of every object, to see whether another extension made it.
      def attribute_dictionaries
        nil
      end

      def get_attribute(*)
        nil
      end

      # Read again after the model changes, since corners can merge with others.
      def vertices
        return @vertices if @vertices && @stamp == Extents.stamp
        @stamp = Extents.stamp
        @points = @lines = nil
        @vertices = @entities.flat_map(&:vertices).uniq
      end

      # x, y, z of every corner in a row.
      def points
        corners = vertices
        @points ||= corners.flat_map do |v|
          p = v.position
          [p.x.to_f, p.y.to_f, p.z.to_f]
        end
      end

      # Its own lines in pairs, or a box around them if there are very many.
      def lines
        vertices
        @lines ||= pairs
      end

      def pairs
        edges = @entities.flat_map { |e| e.is_a?(Sketchup::Face) ? e.edges : [e] }.uniq
        return edges.flat_map { |e| [e.start.position, e.end.position] } if edges.length <= MOST_LINES
        box = @entities.each_with_object(Geom::BoundingBox.new) { |e, all| all.add(e.bounds) }
        Pick::EDGES.map { |i| box.corner(i) }
      end

      def joined?(other)
        !(vertices & other.vertices).empty?
      end

      # The lines that tie moving corners to the rest must keep some length and not flip.
      # steps: how far each moving corner goes.
      def self.crushed?(corners, steps)
        corners.any? do |corner|
          step = steps[corner]
          corner.edges.any? do |edge|
            other = edge.other_vertex(corner)
            theirs = steps[other]
            next false if theirs == step
            before = other.position - corner.position
            after = before - step
            after += theirs if theirs
            after.length.to_f < 0.001 || Commands.dot(before, after) < 0
          end
        end
      end

      # Splits moves into those that keep every shape whole and the entities that have to stay.
      # Holding one back changes what its neighbors do, so this goes on until nothing changes.
      def self.hold_crushed(moves)
        held = []
        loop do
          steps = {}
          moves.each { |e, by| e.vertices.each { |v| steps[v] = by } if e.is_a?(Shape) }
          return [moves, held] if steps.empty?
          bad = moves.select { |e, _| e.is_a?(Shape) && crushed?(e.vertices, steps) }
          return [moves, held] if bad.empty?
          held += bad.map(&:first)
          moves -= bad
        end
      end

      # The one furthest ahead goes first. Otherwise a shape could land exactly where the next one
      # still is, and SketchUp would join them. transform_by_vectors would avoid that too, but it
      # replaces the faces it moves.
      def self.move(entities, moves)
        order = moves.sort_by { |shape, by| -Commands.dot(shape.vertices.first.position, by) / by.length.to_f }
        order.each do |shape, by|
          left = shape.entities.select(&:valid?)
          entities.transform_entities(Geom::Transformation.translation(by), left) unless left.empty?
        end
      end
    end
  end
end
