# frozen_string_literal: true

module Kettle
  module Fwd
    # Facts about the canonical gem, read from the repo root gemspec.
    class Canonical
      attr_reader :root, :spec

      def initialize(root, **_options)
        @root = File.expand_path(root)
        gemspecs = Dir.glob(File.join(@root, "*.gemspec"))
        raise Error, "expected exactly one gemspec in #{@root}, found #{gemspecs.size}" unless gemspecs.size == 1

        # Gemspecs often shell out (git ls-files) relative to their own dir.
        @spec = Dir.chdir(@root) { Gem::Specification.load(gemspecs.first) } # rubocop:disable ThreadSafety/DirChdir
        raise Error, "could not load #{gemspecs.first}" unless @spec
      end

      def name = spec.name
      def version = spec.version
      def homepage = spec.homepage
      def licenses = spec.licenses

      # Leading emoji of the canonical summary plus a space, or "".
      def emoji
        spec.summary.to_s[/\A\p{Extended_Pictographic}\S*\s+/].to_s
      end

      # License text files at the repo root, named after each license.
      def license_files
        licenses.filter_map do |license|
          file = "#{license}.md"
          file if File.file?(File.join(root, file))
        end
      end

      # "~> MAJOR.MINOR" of the canonical version.
      def default_requirement
        "~> #{version.segments.first(2).join(".")}"
      end
    end
  end
end
