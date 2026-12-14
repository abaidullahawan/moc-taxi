# frozen_string_literal: true

# Keeps the app's ~130 wicked_pdf renders working on Rails 7.1.
#
# They were written in the wicked_pdf README style of the Rails 5 era:
#
#   render pdf: 'Invoice', layout: 'pdf.html', template: 'orders/show.pdf.erb'
#
# Rails 7.0 removed format/handler extensions from template and layout names,
# so every one of those now raises "Missing template layouts/pdf.html". Just
# dropping the extension is NOT enough, which is why this is not a
# find-and-replace: the views are `index.pdf.erb` while most layouts are
# `pdf.html.erb`. Rails picks the layout in the TEMPLATE's format only
# (TemplateRenderer#render_with_layout passes [formats.first]), and when the
# layout exists in some other format ActionView::TemplateRenderer#resolve_layout
# swallows the MissingTemplate and renders with NO layout — no stylesheet, no
# company header, silently. The explicit `.html` in the old names is exactly
# what used to bridge that gap.
#
# So this:
#   * strips `.html` / `.pdf` / `.erb` from :template and records the format,
#   * resolves a String :layout to the actual file by name, whatever its
#     format, and hands Rails that template (via a Proc, the one layout form
#     resolve_layout passes through untouched).
#
# When it applies:
#   * a :template or :layout carrying an extension — always. Rails 7.1 cannot
#     render those names at all, so only already-failing calls change. This is
#     what covers the jobs and services that render outside wicked_pdf
#     (EmailJob, GeneratePdfJob, ApplicationRecord's scheduled reports) via
#     ApplicationController.new.render_to_string / ApplicationController.render.
#   * an extensionless :layout ('trial_balance_print', 'layouts/pdf_header') —
#     only while rendering a PDF: inside wicked_pdf's make_and_send_pdf /
#     make_pdf (every `render pdf:`, its header/footer pre-renders and
#     show_as_html), or on a PDF-format request. Elsewhere a plain layout name
#     means what it always meant.
module LegacyPdfRendering
  extend ActiveSupport::Concern

  LEGACY_EXT = /\.(html|pdf)(?:\.erb)?\z|\.erb\z/

  def make_and_send_pdf(*)
    with_legacy_pdf_rendering { super }
  end

  def make_pdf(*)
    with_legacy_pdf_rendering { super }
  end

  # A render counts as a PDF render (PdfRenderContext, which makes the
  # service_url shim embed images) inside wicked_pdf, on a PDF request, or when
  # it names a legacy .pdf/.html template or layout — the last is how the
  # background jobs, which have neither, are recognised.
  def render_to_string(*args, &block)
    args, pdf = normalize_legacy_pdf_render_args(args)
    return super(*args, &block) unless pdf

    PdfRenderContext.within { super(*args, &block) }
  end

  def render(*args, &block)
    args, pdf = normalize_legacy_pdf_render_args(args)
    return super(*args, &block) unless pdf

    PdfRenderContext.within { super(*args, &block) }
  end

  private

  def with_legacy_pdf_rendering
    previous = @_legacy_pdf_rendering
    @_legacy_pdf_rendering = true
    PdfRenderContext.within { yield }
  ensure
    @_legacy_pdf_rendering = previous
  end

  # Returns [args, pdf_render?].
  def normalize_legacy_pdf_render_args(args)
    options = args.first
    unless options.is_a?(Hash) && (options.key?(:template) || options.key?(:layout))
      return [args, rendering_pdf?]
    end

    legacy  = [options[:template], options[:layout]].any? { |n| n.is_a?(String) && n.match?(LEGACY_EXT) }
    options = options.dup
    template = options[:template]
    if template.is_a?(String) && template.match?(LEGACY_EXT)
      format = template[/\.(html|pdf)(?:\.erb)?\z/, 1]
      options[:template] = template.sub(LEGACY_EXT, '')
      options[:formats] ||= [format.to_sym, :pdf, :html].uniq if format
    end

    layout = options[:layout]
    if layout.is_a?(String) && (layout.match?(LEGACY_EXT) || rendering_pdf?)
      resolved = resolve_legacy_pdf_layout(layout)
      options[:layout] = proc { resolved } if resolved
    end

    [[options, *args.drop(1)], legacy || rendering_pdf?]
  end

  def rendering_pdf?
    return true if @_legacy_pdf_rendering

    request&.format&.pdf?
  rescue StandardError
    false
  end

  # 'pdf.html' / 'index_batha.pdf' / 'trial_balance_print' / 'layouts/pdf_header'
  # -> the one layout template with that name, in whichever format it exists
  # (the explicit extension is tried first). nil leaves Rails to report it.
  def resolve_legacy_pdf_layout(name)
    format = name[/\.(html|pdf)(?:\.erb)?\z/, 1]&.to_sym
    base   = name.sub(LEGACY_EXT, '')
    path   = base.include?('/') ? base : "layouts/#{base}"

    [format, :pdf, :html].compact.uniq.each do |fmt|
      return lookup_context.find_template(path, [], false, [], formats: [fmt])
    rescue ActionView::MissingTemplate
      next
    end
    nil
  end
end
