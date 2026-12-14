# How far a PdfExportJob has got, as one 0-100 figure for the navbar's
# Downloads list (ExportStore.write_progress).
#
#    0  queued          the job file exists, Sidekiq has not picked it up
#    3  rendering       building the HTML from the exported records
#   15  loading         wkhtmltopdf "Loading pages (1/n)" -- reports its own %
#   60  preparing       the stages between (counting pages, resolving links,
#                       loading headers and footers)
#   70  printing        "Printing pages (n/n)" -- "Page a of b" where the
#                       wkhtmltopdf build reports it
#   97  saving          writing the file to ExportStore
#  100                  ExportStore.finish_job (the status file, not this)
#
# Only wkhtmltopdf's own output moves the figure within a stage. The unpatched
# build used in development prints no per-page progress while printing, so
# that stage sits at 70 until it ends; the page eases the bar forward instead
# of inventing a number here.
class PdfExportProgress
  LOADING   = 15..60
  PREPARING = 60..70
  PRINTING  = 70..96

  # Several writes a second is plenty for a progress bar polled every 1.5s.
  MIN_INTERVAL = 0.3

  attr_reader :percent, :phase

  def initialize(token)
    @token = token
    @percent = 0
    @phase = 'queued'
    @written_at = nil
  end

  def phase!(phase, percent)
    update(percent, phase, force: true)
  end

  # WickedPdf's progress: callback. A chunk can hold more than one line --
  # "100%\nPrinting pages (2/2)" -- so each is read in order.
  def call(chunk)
    chunk.to_s.split(/[\r\n]+/).each { |line| read_line(line.strip) }
  rescue StandardError => e
    # Progress is decoration: a failure here must never fail the export.
    Rails.logger.warn("[PdfExportProgress] #{@token}: #{e.class}: #{e.message}")
  end

  private

  def read_line(line)
    return if line.empty?

    if (m = line.match(/\((\d+)\/(\d+)\)\s*\z/))
      @stage = m[1].to_i
      @stages = m[2].to_i
      update(stage_range.first, stage_phase, force: true)
    elsif line == 'Done'
      update(PRINTING.last, 'printing', force: true)
    elsif @stage && (fraction = fraction_of(line))
      range = stage_range
      update(range.first + (range.last - range.first) * fraction, stage_phase)
    end
  end

  # "[=====>    ] 40%", or "Page 3 of 12" / "Object 1 of 1".
  def fraction_of(line)
    if (m = line.match(/(\d{1,3})%/))
      m[1].to_f / 100
    elsif (m = line.match(/(?:Page|Object) (\d+) of (\d+)/))
      m[1].to_f / [m[2].to_f, 1].max
    end
  end

  def stage_range
    return LOADING if @stage == 1
    return PRINTING if @stage >= @stages

    # Spread the middle stages across PREPARING, one slice each.
    middle = [@stages - 2, 1].max
    slice = (PREPARING.last - PREPARING.first).to_f / middle
    from = PREPARING.first + slice * (@stage - 2)
    from..(from + slice)
  end

  def stage_phase
    return 'loading' if @stage == 1
    return 'printing' if @stage >= @stages

    'preparing'
  end

  def update(value, phase, force: false)
    value = [[value.floor, @percent].max, 99].min
    changed = value != @percent || phase != @phase
    return unless changed
    return if !force && @written_at && (Time.now - @written_at) < MIN_INTERVAL

    @percent = value
    @phase = phase
    @written_at = Time.now
    ExportStore.write_progress(@token, percent: @percent, phase: @phase)
  end
end
