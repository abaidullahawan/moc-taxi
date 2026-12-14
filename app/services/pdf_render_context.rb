# frozen_string_literal: true

# Marks the stretch of code that is rendering HTML for wkhtmltopdf, so things
# rendered inside it can behave the way a PDF needs. Set by LegacyPdfRendering
# (wicked_pdf renders, PDF-format requests, the jobs' legacy-named renders);
# read by the ActiveStorage `service_url` shim, which embeds images as data:
# URIs while this is active instead of handing wkhtmltopdf a URL to fetch.
#
# Stored in IsolatedExecutionState, so it is per request thread / fiber, and a
# depth counter so nested renders (a PDF's header pre-render inside its page
# render) unwind correctly.
module PdfRenderContext
  KEY = :pdf_render_depth

  def self.active?
    ActiveSupport::IsolatedExecutionState[KEY].to_i.positive?
  end

  def self.within
    state = ActiveSupport::IsolatedExecutionState
    state[KEY] = state[KEY].to_i + 1
    yield
  ensure
    state[KEY] = state[KEY].to_i - 1
  end
end
