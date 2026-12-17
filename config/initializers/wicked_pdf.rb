WickedPdf.config ||= {}

# The wkhtmltopdf binary: WKHTMLTOPDF_PATH if set, else the first of the two
# standard locations that is actually executable.
#
# This was a hard-coded /usr/local/bin/wkhtmltopdf. Production has it there (a
# symlink to /usr/bin/wkhtmltopdf, the Ubuntu package), but a machine with only
# the package installed has nothing at /usr/local/bin, and every PDF (deal
# receipts, reports) failed with "Bad wkhtmltopdf's path". The bundled
# wkhtmltopdf-binary gem is no help there: it ships no build for Ubuntu 22.04+.
#
# Falls back to the old default when neither exists, so the error still names
# the path it expected.
WKHTMLTOPDF_CANDIDATES = %w[/usr/local/bin/wkhtmltopdf /usr/bin/wkhtmltopdf].freeze

WKHTMLTOPDF_LOAD_POLICY = %w[
  --load-error-handling ignore
  --load-media-error-handling ignore
].freeze

WickedPdf.config.merge!(
  exe_path: ENV["WKHTMLTOPDF_PATH"].presence ||
            WKHTMLTOPDF_CANDIDATES.find { |path| File.executable?(path) } ||
            WKHTMLTOPDF_CANDIDATES.first,
  enable_local_file_access: true,
  # PDF HTML often carries dev asset URLs, link_to hrefs and logos that are not
  # reachable when wkhtmltopdf runs in Sidekiq; without this, exit 1 /
  # ContentNotFoundError fails the whole export after pages are printed.
  extra: WKHTMLTOPDF_LOAD_POLICY,
  disable_external_links: true
)


# WickedPdf.config = {
#   exe_path: '/Users/devbox/.rvm/gems/ruby-3.0.0/bin/wkhtmltopdf',
#   enable_local_file_access: true,
#   load_error_handling: 'ignore'
# }
