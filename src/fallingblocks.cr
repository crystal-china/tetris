require "./board"

class FallingBlocks < PF::Game
  include PF
  PIXEL_5X7    = {{ read_file("#{__DIR__}/../lib/pixelfont/fonts/pixel-5x7.txt") }}
  KEY_BINDINGS = {
    Key::Code::D      => "right",
    Key::Code::Right  => "right",
    Key::Code::A      => "left",
    Key::Code::Left   => "left",
    Key::Code::S      => "soft drop",
    Key::Code::Down   => "soft drop",
    Key::Code::W      => "rotate right",
    Key::Code::Up     => "rotate right",
    Key::Code::Z      => "rotate left",
    Key::Code::X      => "rotate right",
    Key::Code::Space  => "hard drop",
    Key::Code::Escape => "reset",
  }

  @font : Pixelfont::Font = Pixelfont::Font.new(io: IO::Memory.new(PIXEL_5X7))
  @field = Board.new(WIDTH, HEIGHT)
  @move_target : Vec2(Int32) = Vec[0, 0]
  @fall_speed = 1.0 # Blocks per second
  @move = Interval.new(0.2.seconds)
  @left_repeat = Interval.new(60.milliseconds)
  @right_repeat = Interval.new(60.milliseconds)
  @left_delay = Timeout.new(0.2.seconds)
  @right_delay = Timeout.new(0.2.seconds)
  @state = GameState::Normal
  @pending_lines = [] of Int32
  @line_blink = Interval.new(20.milliseconds)
  @animation_wait = Timeout.new(0.3.seconds)
  @cleared = 0
  @time_to_settle = 0.3.seconds
  @settle = 0.seconds
  @soft_drop_hold_time = 0.0
  @soft_drop_max_speed = 80.0
  @soft_drop_ramp_duration = 0.3

  def initialize(*args, **kwargs)
    super

    @falling = Shape.random
    @next = Array(Shape).new(3) { Shape.random }
    @move.pause
    @left_repeat.pause
    @right_repeat.pause

    keys.map(KEY_BINDINGS)

    new_drop
  end

  def collides?(at : Vec2(Int))
    @falling.any? do |(p, v)|
      next false unless v > 0
      cell = @field[at + p]?
      cell.nil? || cell > 0
    end
  end

  def collides?
    collides?(@falling.pos)
  end

  def collides?(at : Vec2(Float))
    # A fractional height overlaps both adjacent grid positions.
    top = Vec[at.x.to_i, at.y.floor.to_i]
    bottom = Vec[at.x.to_i, at.y.ceil.to_i]
    collides?(top) || (top != bottom && collides?(bottom))
  end

  def collides_right?
    collides?(@falling.pos + Vec[1, 0])
  end

  def collides_left?
    collides?(@falling.pos + Vec[-1, 0])
  end

  def collides_down?
    collides?(Vec[@falling.pos.x.to_i, @falling.pos.y.floor.to_i + 1])
  end

  def landing_position : Vec2(Int32)
    position = Vec[@falling.pos.x.to_i, @falling.pos.y.floor.to_i]
    until collides?(position + Vec[0, 1])
      position += Vec[0, 1]
    end
    position
  end

  # Split large vertical movement into cell-sized steps so we never skip collisions.
  def fall_by(distance : Float64)
    remaining = distance
    while remaining > 0.0
      break if collides_down?

      frac = @falling.pos.y - @falling.pos.y.floor
      max_step = frac > 0.0 ? 1.0 - frac : 1.0
      step = {remaining, max_step}.min

      @falling.pos.y = @falling.pos.y + step
      remaining -= step
    end
  end

  def try_move(dx : Int32)
    return if dx > 0 && collides_right?
    return if dx < 0 && collides_left?
    @falling.pos.x = @falling.pos.x + dx
  end

  # Just jiggle the piece around a bunch, I guess.
  def kick?
    @falling.pos += Vec[1, 0]
    return true unless collides?
    @falling.pos += Vec[-2, 0]
    return true unless collides?
    @falling.pos += Vec[1, -1]
    return true unless collides? # Floor kick
    @falling.pos += Vec[0, 1]
    false
  end

  def lines
    @field.full_lines
  end

  def new_drop
    @settle = @time_to_settle
    @soft_drop_hold_time = 0.0
    @falling = @next.shift
    @next << Shape.random
    @falling.pos = Vec[@field.width / 2 - 1, 0.0]
    @state = GameState::GameOver if collides?(@falling.pos.to_i)
  end

  private def finish_lock(cleared_rows : Int32 = 0)
    # Only visible rows clear, so every hidden cell moves down by this count.
    topped_out = @falling.any? do |(point, value)|
      value > 0 && @falling.pos.y.to_i + point.y + cleared_rows < Board::HIDDEN_ROWS
    end

    if topped_out
      @state = GameState::GameOver
    else
      @state = GameState::Normal
      new_drop
    end
  end

  def update(delta_time)
    ds = delta_time.total_seconds

    if keys["reset"].pressed?
      @cleared = 0
      @field = Board.new(WIDTH, HEIGHT)
      @pending_lines.clear
      @animation_wait.reset
      @line_blink.reset
      @state = GameState::Normal
      new_drop
      return
    end

    case @state
    when GameState::Normal
      if keys["right"].pressed?
        try_move(1)
        @right_delay.reset
        @right_repeat.reset
        @right_repeat.pause
      end

      if keys["right"].held?
        @right_delay.update(delta_time) do
          @right_repeat.resume
        end
        if @right_delay.triggered?
          @right_repeat.update(delta_time) { try_move(1) }
        end
      else
        @right_delay.reset
        @right_repeat.reset
        @right_repeat.pause
      end

      if keys["left"].pressed?
        try_move(-1)
        @left_delay.reset
        @left_repeat.reset
        @left_repeat.pause
      end

      if keys["left"].held?
        @left_delay.update(delta_time) do
          @left_repeat.resume
        end
        if @left_delay.triggered?
          @left_repeat.update(delta_time) { try_move(-1) }
        end
      else
        @left_delay.reset
        @left_repeat.reset
        @left_repeat.pause
      end

      if keys["rotate right"].pressed?
        @falling.rotate_right
        @falling.rotate_left if collides? && !kick?
      end

      if keys["rotate left"].pressed?
        @falling.rotate_left
        @falling.rotate_right if collides? && !kick?
      end

      grounded_before_drop = collides_down?
      @settle = @time_to_settle unless grounded_before_drop

      if keys["hard drop"].pressed?
        @falling.pos = landing_position.to_f
        @settle = 0.seconds
        @soft_drop_hold_time = 0.0
      elsif keys["soft drop"].held?
        unless collides?
          @soft_drop_hold_time += ds
          soft_drop_ratio = {@soft_drop_hold_time / @soft_drop_ramp_duration, 1.0}.min
          soft_drop_speed = @soft_drop_max_speed * soft_drop_ratio
          fall_by(soft_drop_speed * ds)
          # pp soft_drop_speed, @falling.pos, "\n"
        end
      else
        @soft_drop_hold_time = 0.0
      end

      if collides_down?
        @falling.pos.y = @falling.pos.y.floor
        # A landing frame includes airborne time; start its countdown next frame.
        @settle -= delta_time if grounded_before_drop
        if @settle.to_f <= 0
          # Never stamp an invalid piece over occupied cells or the boundary.
          if collides?(@falling.pos.to_i)
            @state = GameState::GameOver
            return
          end
          @field.draw(@falling, @falling.pos.round.to_i) { |src, dst| src + dst }

          @pending_lines = lines
          if @pending_lines.empty?
            finish_lock
          else
            @state = GameState::ClearingLines
            @animation_wait.reset
            @line_blink.reset
          end
        end
      else
        fall_by((@fall_speed + (@cleared // 10)) * ds)
      end
    when GameState::ClearingLines
      # Presses during the animation must not act on the next piece.
      {"left", "right", "rotate left", "rotate right", "hard drop"}.each do |action|
        keys[action].pressed?
      end

      @line_blink.update(delta_time) do
        @pending_lines.each do |y|
          c = rand(1u8...Shape::PALLET.size.to_u8)
          1.upto(@field.width - 2) do |x|
            @field[x, y] = c
          end
        end
      end

      @animation_wait.update(delta_time) do
        cleared_rows = @field.clear_lines
        @cleared += cleared_rows
        @pending_lines.clear
        finish_lock(cleared_rows)
      end
    when GameState::GameOver
    end
  end

  def frame(delta_time)
    window.draw do
      window.clear(50, 50, 50)

      4.upto(@field.height) do |y|
        window.draw_line(Vec[0, y * SCALE], Vec[SCALE * @field.width, y * SCALE], RGBA[60, 60, 60])
        0.upto(@field.width) do |x|
          window.draw_line(Vec[x * SCALE, 4 * SCALE], Vec[x * SCALE, SCALE * @field.height], RGBA[80, 80, 80])
        end
      end

      @field.each_point do |p|
        if @field[p] > 0
          pos = p * SCALE
          c = @field[p]
          Square.new(Shape::PALLET[(c - 1) % Shape::PALLET.size]).draw_to(window, at: Rect[pos.to_i, Vec[SCALE, SCALE]])
        end
      end

      @next.each_with_index do |shape, i|
        x = @field.width * SCALE + (SCALE // 2)
        y = (i * 4) * SCALE + (i * (SCALE // 2))
        shape.draw_to(window, Vec[x, y], SCALE)
      end

      if @state.normal?
        landing = landing_position
        if landing.y > @falling.pos.y
          @falling.each do |(point, value)|
            next if value == 0
            pos = (landing + point) * SCALE
            window.draw_rect(pos + Vec[2, 2], pos + Vec[SCALE - 3, SCALE - 3], RGBA[140, 140, 140])
          end
        end
        @falling.draw_to(window, @falling.pos * SCALE, SCALE)
      end
      window.draw_string(<<-TEXT, @field.width * SCALE + SCALE // 2, @next.size * 5 * SCALE + SCALE // 2, @font, PF::Colors::White)
      Lines: #{@cleared}
      TEXT

      if @state.game_over?
        window.draw_string(<<-TEXT, (@field.width * SCALE) // 2 - @font.width_of("Game Over!") // 2, SCALE, @font, PF::Colors::White)
        Game Over!
        TEXT
      end
    end
  end
end
