# frozen_string_literal: true

module Kettle
  module Fwd
    # File-level changes needed to bring fwd/<name>/ in line with generated output.
    class Plan
      Action = Struct.new(:path, :kind, :content)

      attr_reader :root, :actions

      def initialize(root, files, managed_dirs: [], **_options)
        @root = root
        @actions = files.map { |path, (content, policy)| action_for(path, content, policy) }
        @actions.concat(extras(files.keys, managed_dirs))
      end

      # @return [Array<Action>] creates and updates
      def changes = actions.select { |a| %i[create update].include?(a.kind) }

      def drift? = actions.any? { |a| %i[create update extra].include?(a.kind) }

      def apply!
        changes.each do |action|
          full = File.join(root, action.path)
          FileUtils.mkdir_p(File.dirname(full))
          File.write(full, action.content)
        end
      end

      private

      def action_for(path, content, policy)
        full = File.join(root, path)
        kind = if !File.exist?(full) then :create
        elsif policy == :create_only || File.read(full) == content then :unchanged
        else :update
        end
        Action.new(path: path, kind: kind, content: content)
      end

      # Files in managed dirs that kettle-fwd does not generate. Reported, never deleted.
      def extras(paths, managed_dirs)
        managed_dirs.flat_map do |dir|
          Dir.glob("**/*", File::FNM_DOTMATCH, base: File.join(root, dir))
            .map { |rel| File.join(dir, rel) }
            .select { |rel| File.file?(File.join(root, rel)) }
        end.reject { |rel| paths.include?(rel) }.sort.map { |rel| Action.new(path: rel, kind: :extra) }
      end
    end
  end
end
