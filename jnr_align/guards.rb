require 'json'

module JNR
  module AlignDistribute
    # Reasons an object should stay where it is. Each guard gets the object and the move
    # and returns the end of a sentence that starts with the object's name, or nil.
    # What is known here about other JNR extensions is listed in docs/integration.md in the repository. Keep the two the same.
    module Guards
      BIM = 'SweepcraftBIM'.freeze # the name JNRAMRSU stores its data under
      RAILING = 'JNR_Railing'.freeze
      SURVEY = 'SiteSurveyTools'.freeze

      KNOWN = [BIM, RAILING, SURVEY].freeze

      @list = {}

      module_function

      def add(id, &block)
        @list[id.to_s] = block
      end

      def remove(id)
        @list.delete(id.to_s)
      end

      # Whether another JNR extension made this. Most objects are nobody's, and this is much quicker
      # than asking for every setting.
      def partner?(entity)
        all = entity.attribute_dictionaries
        !all.nil? && KNOWN.any? { |name| all[name] }
      end

      def reason(entity, vector)
        return loose_reason(entity) if entity.is_a?(Shape)
        return 'is locked.' if entity.respond_to?(:locked?) && entity.locked?
        why = partner?(entity) ? host_reason(entity) || bim(entity, vector) : nil
        return why if why
        @list.each do |id, block|
          begin
            why = block.call(entity, vector)
            return why if why.is_a?(String)
          rescue StandardError => e
            # A fault in another extension must not stop this one.
            puts "JNR Align & Distribute: guard #{id}: #{e.message}"
          end
        end
        nil
      end

      # Loose faces inside an open group that another extension draws again from its own settings.
      def loose_reason(shape)
        maker = (shape.model.active_path || []).map { |e| drawn_by(e) }.compact.first
        maker && "is drawn by #{maker}, which would undo the change."
      end

      # True while a railing shows its line, or a stair its faces, to be changed by hand. JNR Stair and
      # Railing reads those again when the group is closed, so moving them is kept. See rule.md, section 6.
      def open_to_edit?(entity)
        %w[JNR_Stair JNR_Railing].any? { |name| entity.get_attribute(name, 'editing') }
      end

      def drawn_by(entity)
        return nil if open_to_edit?(entity)
        [entity, entity.respond_to?(:definition) ? entity.definition : nil].compact.each do |e|
          found = (e.attribute_dictionaries || []).map(&:name).find { |n| Faces::DRAWN_BY.key?(n) }
          return Faces::DRAWN_BY[found] if found
        end
        nil
      end

      # Objects that follow another one, when that one can not be moved in their place.
      def host_reason(entity)
        source = read(entity, RAILING, 'spec')['source']
        # Once its stair is deleted, a railing is on its own.
        on_stair = source.is_a?(Hash) && source['kind'] == 'stair' && Partners.stair_of(entity)
        return 'follows its stair. Move the stair instead.' if on_stair
        return 'follows its toposolid. Move the toposolid instead.' if entity.get_attribute(SURVEY, 'owner_pid')
        return 'belongs to its wall. Close the wall group and click it there.' if entity.get_attribute(BIM, 'opening')
        return 'follows its walls. Move the walls instead.' if read(entity, BIM, 'element')['category'] == 'Room'
        nil
      end

      # What really has to move for these objects: hosts in place of what follows them, and
      # nothing that will follow something else that is selected.
      def independent(objects)
        return objects unless objects.any? { |e| partner?(e) }
        objects = objects.map { |e| Partners.host(e) }.uniq
        ids = objects.map { |e| e.respond_to?(:persistent_id) ? e.persistent_id : nil }.compact
        walls = objects.any? { |e| read(e, BIM, 'element')['category'] == 'Wall' }
        objects.reject do |e|
          link = read(e, SURVEY, 'follows')
          data = read(e, BIM, 'element')
          linked = walls && data['linked'] != false && (data['source'] || data['seed'])
          host_reason(e) || linked || ids.include?(link['pid']) || ids.include?(link['box'])
        end
      end

      # What Partners.settle can not write down.
      def bim(entity, vector)
        data = read(entity, BIM, 'element')
        return nil if data.empty?
        return 'is inside a group you are editing. Close that group first.' if entity.model.active_path
        if Partners::SHAPES.include?(data['category']) && !Partners.bim?
          return 'needs JNRAMRSU to be turned on before it can move.'
        end
        return nil if vector.z.to_f.abs <= 1.0e-4 || data['category'] != 'Stair'
        'gets its height from its level. Change that in the BIM panel.'
      end

      # Why an object must not be turned, or nil.
      def turn_reason(entity)
        return 'keeps its surveyed bearings, so it is not turned.' if entity.attribute_dictionary(SURVEY)
        category = read(entity, BIM, 'element')['category']
        return nil if category.nil? || %w[Column Stair].include?(category)
        "is a JNRAMRSU #{category.downcase}. Turn it with its own Edit tool."
      end

      # Settings stored as JSON, or an empty hash.
      def read(entity, dictionary, key)
        raw = entity.get_attribute(dictionary, key)
        data = raw.is_a?(String) ? JSON.parse(raw) : nil
        data.is_a?(Hash) ? data : {}
      rescue JSON::ParserError
        {}
      end
    end
  end
end
