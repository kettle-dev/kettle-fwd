# frozen_string_literal: true

require "fileutils"
require "optparse"

module Kettle
  module Fwd
    # kettle-fwd plan|apply|check [--root DIR]
    class CLI
      COMMANDS = %w[plan apply check].freeze

      def self.call(argv, out: $stdout, err: $stderr, **options)
        new(out: out, err: err, **options).call(argv)
      end

      def initialize(out:, err:, **_options)
        @out = out
        @err = err
      end

      # @return [Integer] exit status
      def call(argv)
        root = Dir.pwd
        args = OptionParser.new do |o|
          o.banner = "Usage: kettle-fwd {#{COMMANDS.join("|")}} [--root DIR]"
          o.on("--root DIR", "Canonical gem repo root (default: cwd)") { |v| root = v }
        end.parse(argv)
        command = args.first
        unless COMMANDS.include?(command)
          @err.puts "Usage: kettle-fwd {#{COMMANDS.join("|")}} [--root DIR]"
          return 2
        end

        plan = build_plan(File.expand_path(root))
        report(plan)
        case command
        when "apply"
          plan.apply!
          0
        when "check" then plan.drift? ? 1 : 0
        else 0
        end
      rescue Error, OptionParser::ParseError => e
        @err.puts "kettle-fwd: #{e.message}"
        2
      end

      private

      def build_plan(root)
        canonical = Canonical.new(root)
        generators = Config.load_all(root).map { |config| Generator.new(config, canonical) }
        files = generators.map(&:files).reduce({}, :merge)
        Plan.new(root, files, managed_dirs: generators.map(&:dir))
      end

      def report(plan)
        plan.actions.reject { |a| a.kind == :unchanged }.each { |a| @out.puts "#{a.kind.to_s.ljust(7)} #{a.path}" }
        @out.puts "kettle-fwd: #{plan.drift? ? "#{plan.actions.count { |a| a.kind != :unchanged }} change(s)" : "up to date"}"
      end
    end
  end
end
