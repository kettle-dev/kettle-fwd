# frozen_string_literal: true

require "version_gem"
require_relative "fwd/version"

module Kettle
  # Generates thin forwarding ("fwd") gems into fwd/<name>/ of a canonical gem's repo.
  module Fwd
    class Error < StandardError; end

    CONFIG_PATH = ".kettle/fwd.yml"

    autoload :Canonical, "kettle/fwd/canonical"
    autoload :CLI, "kettle/fwd/cli"
    autoload :Config, "kettle/fwd/config"
    autoload :Generator, "kettle/fwd/generator"
    autoload :Plan, "kettle/fwd/plan"
  end
end

Kettle::Fwd::Version.class_eval do
  extend VersionGem::Basic
end
