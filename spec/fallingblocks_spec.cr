require "spec"
require "pixelfaucet"
require "../src/board"
require "../src/sqare"
require "../src/shape"
require "../src/gamestate"
require "../src/fallingblocks"

# Match the entry point without starting its game loop.
SCALE  = 16
WIDTH  = Board::WIDTH
HEIGHT = Board::HEIGHT

# Exercise the actual update loop with SDL's headless drivers.
ENV["SDL_VIDEODRIVER"] = "dummy"
ENV["SDL_AUDIODRIVER"] = "dummy"

class FallingBlocks
  getter field, state, cleared
  property falling : Shape

  def upcoming
    @next
  end

  def poll_input_events
    engine_poll_events
  end
end

private def with_falling_blocks(&)
  PF::Keyboard.instance.keys.clear
  game = FallingBlocks.new((WIDTH + 5) * SCALE, HEIGHT * SCALE, 1)
  yield game
ensure
  game.try &.window.close
  Sdl3.quit
  PF::Keyboard.instance.keys.clear
end

private def prepare_two_line_clear(game)
  game.falling = Shape.shape(:O)
  game.falling.pos = PF2d::Vec[5.0, 0.0]
  game.upcoming[0] = Shape.shape(:T)
  22.upto(23) do |y|
    (1...WIDTH - 1).each do |x|
      game.field[x, y] = x == 5 || x == 6 ? 0u8 : 1u8
    end
  end
  game.field[2, 21] = 3u8
end

private def hard_drop_piece(game, delta = 16.milliseconds)
  game.keys["hard drop"].down = true
  game.update(delta)
  game.keys["hard drop"].down = false
end

private def send_physical_key(game, code, down, repeated = false)
  event = LibSdl3::Event.new
  event.keyboard = LibSdl3::KeyboardEvent.new(
    type: down ? LibSdl3::EventType::KeyDown : LibSdl3::EventType::KeyUp,
    window_id: game.window.id.not_nil!,
    scancode: code,
    down: LibC::Char.new(down ? 1 : 0),
    repeat: LibC::Char.new(repeated ? 1 : 0),
  )
  LibSdl3.push_event(pointerof(event)).should eq(1)
  game.poll_input_events
end

describe FallingBlocks do
  it "starts the full animation delay at lock time and spawns only after clearing" do
    with_falling_blocks do |game|
      prepare_two_line_clear(game)
      piece = game.falling
      queue = game.upcoming.dup
      game.update(2.seconds)

      # A slow lock frame must not consume the new animation's delay.
      hard_drop_piece(game, 400.milliseconds)
      game.state.to_s.should eq("ClearingLines")
      game.cleared.should eq(0)
      game.falling.same?(piece).should be_true
      game.upcoming.should eq(queue)
      game.frame(0.seconds)

      game.update(299.milliseconds)
      game.state.to_s.should eq("ClearingLines")
      game.cleared.should eq(0)

      game.update(1.millisecond)
      game.state.should eq(GameState::Normal)
      game.cleared.should eq(2)
      game.field.full_lines.should be_empty
      game.field[2, 23].should eq(3u8)
      game.falling.same?(queue.first).should be_true
      game.falling.pos.y.should eq(0.0)
      game.upcoming.size.should eq(3)
      game.frame(0.seconds)
    end
  end

  it "freezes gameplay during clearing and discards presses made during the animation" do
    with_falling_blocks do |game|
      prepare_two_line_clear(game)
      hard_drop_piece(game)
      piece = game.falling
      position = piece.pos
      cells = piece.data.to_a
      queue = game.upcoming.dup
      board = game.field.data.dup

      {"right", "rotate right", "hard drop", "soft drop"}.each do |action|
        game.keys[action].down = true
      end
      game.update(100.milliseconds)

      game.falling.same?(piece).should be_true
      game.falling.pos.should eq(position)
      game.falling.data.to_a.should eq(cells)
      game.upcoming.should eq(queue)
      # Flashing can recolor the full rows; all other rows must stay fixed.
      game.field.data[0, WIDTH * 22].should eq(board[0, WIDTH * 22])

      game.update(200.milliseconds)
      game.falling.same?(queue.first).should be_true
      game.update(0.seconds)
      game.falling.same?(queue.first).should be_true
      game.falling.pos.y.should eq(0.0)
      game.falling.pos.x.should eq(WIDTH / 2 - 1)
      game.falling.data.to_a.should eq(Shape.shape(:T).data.to_a)
    end
  end

  it "keeps Game Over terminal even when the lock frame exceeds the animation timeout" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 2.0]
      game.field[5, 4] = 1u8
      game.field[6, 4] = 1u8

      game.update(300.milliseconds)
      game.state.should eq(GameState::GameOver)
      board = game.field.data.dup
      game.update(5.seconds)
      game.state.should eq(GameState::GameOver)
      game.field.data.should eq(board)
      game.cleared.should eq(0)
    end
  end

  it "cancels a pending animation when reset is pressed" do
    with_falling_blocks do |game|
      prepare_two_line_clear(game)
      hard_drop_piece(game)
      game.update(150.milliseconds)

      game.keys["reset"].down = true
      game.update(2.seconds)
      game.keys["reset"].down = false
      game.state.should eq(GameState::Normal)
      game.cleared.should eq(0)
      game.field.full_lines.should be_empty
      game.falling.pos.y.should eq(0.0)
      (1...WIDTH - 1).each { |x| game.field[x, 23].should eq(0u8) }

      prepare_two_line_clear(game)
      hard_drop_piece(game)
      game.update(150.milliseconds)
      game.cleared.should eq(0)
      game.update(150.milliseconds)
      game.cleared.should eq(2)
    end
  end

  it "spawns immediately when a locked piece does not complete any lines" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 0.0]
      next_piece = game.upcoming.first

      hard_drop_piece(game)

      game.state.should eq(GameState::Normal)
      game.cleared.should eq(0)
      game.falling.same?(next_piece).should be_true
      game.falling.pos.y.should eq(0.0)
    end
  end

  it "restarts the delay for each clear and counts each batch once" do
    with_falling_blocks do |game|
      2.times do |batch|
        prepare_two_line_clear(game)
        hard_drop_piece(game)
        game.update(299.milliseconds)
        game.cleared.should eq(batch * 2)
        game.update(1.millisecond)
        game.cleared.should eq((batch + 1) * 2)
      end

      game.update(1.second)
      game.cleared.should eq(4)
    end
  end

  it "ends the game when the next piece spawns on an occupied cell without changing the stack" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[1.0, 10.0]
      game.upcoming[0] = Shape.shape(:T)
      game.field[6, 1] = 7u8

      hard_drop_piece(game)

      game.state.should eq(GameState::GameOver)
      game.field[6, 1].should eq(7u8)
      game.field[5, 1].should eq(0u8)
      game.field[7, 1].should eq(0u8)
      board = game.field.data.dup
      game.keys["right"].down = true
      game.keys["hard drop"].down = true
      game.update(1.second)
      game.field.data.should eq(board)
      game.state.should eq(GameState::GameOver)
    end
  end

  it "allows a spawn with occupied cells in the template's empty area or directly below it" do
    with_falling_blocks do |game|
      game.upcoming[0] = Shape.shape(:T)
      game.field[5, 0] = 2u8 # Empty top row of T.
      game.field[5, 2] = 3u8 # Empty bottom-left corner of T.
      game.field[6, 3] = 7u8 # Directly below T's bottom cell.
      board = game.field.data.dup

      game.new_drop

      game.state.should eq(GameState::Normal)
      game.collides?(game.falling.pos.to_i).should be_false
      game.collides_down?.should be_true
      game.field.data.should eq(board)
    end
  end

  it "checks the next spawn for overlap after the clearing animation finishes" do
    with_falling_blocks do |game|
      prepare_two_line_clear(game)
      game.field[6, 0] = 7u8 # Moves into the next T's bottom cell after two clears.
      game.falling.pos.y = 5.0

      hard_drop_piece(game)
      game.state.should eq(GameState::ClearingLines)
      game.update(300.milliseconds)

      game.cleared.should eq(2)
      game.field[6, 2].should eq(7u8)
      game.state.should eq(GameState::GameOver)
      board = game.field.data.dup
      game.update(1.second)
      game.field.data.should eq(board)
    end
  end

  it "allows a spawn when clearing moves an obstructing cell below the spawn area" do
    with_falling_blocks do |game|
      prepare_two_line_clear(game)
      game.field[6, 1] = 7u8
      game.falling.pos.y = 5.0

      hard_drop_piece(game)
      game.state.should eq(GameState::ClearingLines)
      game.update(300.milliseconds)

      game.cleared.should eq(2)
      game.field[6, 3].should eq(7u8)
      game.state.should eq(GameState::Normal)
      game.collides?(game.falling.pos.to_i).should be_false
      game.collides_down?.should be_true
    end
  end

  it "does not top out when only the piece's empty top row is hidden" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:T)
      game.falling.pos = PF2d::Vec[5.0, 3.0]
      game.field[6, 6] = 1u8
      next_piece = game.upcoming.first

      game.update(300.milliseconds)

      game.state.should eq(GameState::Normal)
      game.falling.same?(next_piece).should be_true
      game.field[5, 3].should eq(0u8)
      game.field[5, 4].should eq(6u8)
      game.field[6, 5].should eq(6u8)
    end
  end

  it "tops out when an occupied part of the locked piece remains hidden" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 3.0]
      game.field[5, 5] = 1u8
      queue = game.upcoming.dup

      game.update(300.milliseconds)

      game.state.should eq(GameState::GameOver)
      game.upcoming.should eq(queue)
      game.field[5, 3].should eq(4u8)
      game.field[5, 4].should eq(4u8)
    end
  end

  it "lets a line clear move the locked piece's hidden cells into the visible field" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 3.0]
      (1...WIDTH - 1).each do |x|
        game.field[x, 4] = x == 5 || x == 6 ? 0u8 : 1u8
      end
      game.field[5, 5] = 1u8
      next_piece = game.upcoming.first

      game.update(300.milliseconds)
      game.state.should eq(GameState::ClearingLines)
      game.cleared.should eq(0)
      game.update(300.milliseconds)

      game.state.should eq(GameState::Normal)
      game.cleared.should eq(1)
      game.falling.same?(next_piece).should be_true
      game.field[5, 3].should eq(0u8)
      game.field[5, 4].should eq(4u8)
      game.field[6, 4].should eq(4u8)
    end
  end

  it "still tops out if a line clear leaves occupied cells in the hidden area" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:I)
      game.falling.pos = PF2d::Vec[5.0, 1.0]
      (1...WIDTH - 1).each { |x| game.field[x, 4] = x == 6 ? 0u8 : 1u8 }
      game.field[6, 5] = 1u8
      queue = game.upcoming.dup

      game.update(300.milliseconds)
      game.state.should eq(GameState::ClearingLines)
      game.update(300.milliseconds)

      game.cleared.should eq(1)
      game.state.should eq(GameState::GameOver)
      game.field[6, 2].should eq(1u8)
      game.upcoming.should eq(queue)
    end
  end

  it "does not stamp an overlapping piece into the board when locking" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 22.0]
      game.field[5, 22] = 7u8
      board = game.field.data.dup

      game.update(300.milliseconds)

      game.field.data.should eq(board)
      game.state.should eq(GameState::GameOver)
    end
  end

  {"right" => 7, "left" => 4}.each do |action, obstacle_x|
    it "blocks #{action} movement whenever a fractional lower edge would overlap the stack" do
      {0.01, 0.1, 0.249, 0.25, 0.75}.each do |fraction|
        with_falling_blocks do |game|
          game.falling = Shape.shape(:O)
          game.falling.pos = PF2d::Vec[5.0, 10.0]
          game.field[obstacle_x, 12] = 1u8
          game.fall_by(fraction)
          board = game.field.data.dup

          game.keys[action].down = true
          game.update(16.milliseconds)

          game.falling.pos.x.should eq(5.0)
          game.falling.pos.y.should be_close(10.0 + fraction + 0.016, 1e-9)
          game.field.data.should eq(board)
          game.state.should eq(GameState::Normal)
        end
      end
    end
  end

  it "allows sideways movement onto a support when the piece is exactly aligned to a row" do
    {-1, 1}.each do |direction|
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 10.0]
        game.field[direction < 0 ? 4 : 7, 12] = 1u8

        game.try_move(direction)
        game.update(0.seconds)

        game.falling.pos.should eq(PF2d::Vec[5.0 + direction, 10.0])
        game.collides_down?.should be_true
      end
    end
  end

  it "allows fractional sideways movement when there is space below the lower edge" do
    {-1, 1}.each do |direction|
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 10.2]
        game.field[direction < 0 ? 4 : 7, 13] = 1u8

        game.try_move(direction)
        game.update(16.milliseconds)

        game.falling.pos.x.should eq(5.0 + direction)
        game.falling.pos.y.should be_close(10.216, 1e-9)
      end
    end
  end

  {"rotate right", "rotate left"}.each do |action|
    it "allows #{action} on a support without an unnecessary kick" do
      with_falling_blocks do |game|
        game.falling = Shape.shape(:T)
        game.falling.pos = PF2d::Vec[5.0, 10.0]
        game.field[6, 13] = 1u8
        piece = game.falling
        expected = Shape.shape(:T)
        if action == "rotate right"
          expected.rotate_right
        else
          expected.rotate_left
        end

        game.keys[action].down = true
        game.update(0.seconds)

        game.falling.same?(piece).should be_true
        game.falling.pos.should eq(PF2d::Vec[5.0, 10.0])
        game.falling.data.should eq(expected.data)
        game.collides_down?.should be_true
        game.collides?.should be_false
      end
    end
  end

  it "restores the shape and fractional position when all rotation kicks are blocked" do
    {"rotate right", "rotate left"}.each do |action|
      with_falling_blocks do |game|
        game.falling = Shape.shape(:T)
        game.falling.pos = PF2d::Vec[5.0, 10.2]
        5.upto(7) { |x| game.field[x, 10] = 1u8 }
        cells = game.falling.data.dup
        board = game.field.data.dup

        game.keys[action].down = true
        game.update(0.seconds)

        game.falling.data.should eq(cells)
        game.falling.pos.x.should eq(5.0)
        game.falling.pos.y.should be_close(10.2, 1e-9)
        game.field.data.should eq(board)
        game.collides?.should be_false
      end
    end
  end

  it "checks the occupied cells above zero using floor rather than truncation" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, -0.2]
      game.collides?.should be_true

      game.falling = Shape.shape(:T)
      game.falling.pos = PF2d::Vec[5.0, -0.2]
      game.collides?.should be_false

      game.field[5, 0] = 1u8
      game.collides?.should be_true
    end
  end

  it "stops a large fall at the exact landing row without penetrating blocks or the floor" do
    {18, 24}.each do |support_y|
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 10.2]
        game.field[6, support_y] = 1u8 if support_y < 24

        game.fall_by(100.0)

        game.falling.pos.y.should eq((support_y - 2).to_f)
        game.collides_down?.should be_true
        game.collides?.should be_false
      end
    end
  end

  {"right" => {5, 6}, "left" => {6, 5}}.each do |action, (upper_x, lower_x)|
    it "restores the full lock delay after moving #{action} off a ledge and landing again" do
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 10.0]
        game.field[upper_x, 12] = 1u8
        game.field[lower_x, 14] = 1u8
        piece = game.falling
        next_piece = game.upcoming.first
        game.update(250.milliseconds)

        game.keys[action].down = true
        game.update(16.milliseconds)
        game.keys[action].down = false
        game.collides_down?.should be_false
        game.update(2.seconds)
        game.falling.pos.y.should eq(12.0)
        game.collides_down?.should be_true

        game.update(299.milliseconds)
        game.falling.same?(piece).should be_true
        game.field[lower_x, 12].should eq(0u8)
        game.update(1.millisecond)
        game.falling.same?(next_piece).should be_true
        game.field[lower_x, 12].should eq(4u8)
      end
    end
  end

  it "restores the delay even when moving off a ledge and soft dropping onto another in one frame" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 10.0]
      game.field[5, 12] = 1u8
      game.field[6, 14] = 1u8
      piece = game.falling
      next_piece = game.upcoming.first
      game.update(250.milliseconds)

      game.keys["right"].down = true
      game.keys["soft drop"].down = true
      game.update(100.milliseconds)
      game.keys["right"].down = false
      game.keys["soft drop"].down = false
      game.falling.same?(piece).should be_true
      game.falling.pos.should eq(PF2d::Vec[6.0, 12.0])

      game.update(299.milliseconds)
      game.falling.same?(piece).should be_true
      game.update(1.millisecond)
      game.falling.same?(next_piece).should be_true
    end
  end

  it "does not charge a slow soft-drop landing frame against the lock delay" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 10.0]
      game.field[6, 14] = 1u8
      piece = game.falling
      next_piece = game.upcoming.first

      game.keys["soft drop"].down = true
      game.update(500.milliseconds)
      game.keys["soft drop"].down = false
      game.falling.same?(piece).should be_true
      game.falling.pos.y.should eq(12.0)

      game.update(299.milliseconds)
      game.falling.same?(piece).should be_true
      game.update(1.millisecond)
      game.falling.same?(next_piece).should be_true
    end
  end

  it "restores the lock delay when rotation removes the piece's support" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:T)
      game.falling.pos = PF2d::Vec[5.0, 10.0]
      game.field[5, 12] = 1u8
      game.field[6, 15] = 1u8
      piece = game.falling
      next_piece = game.upcoming.first
      game.update(250.milliseconds)

      game.keys["rotate left"].down = true
      game.update(16.milliseconds)
      game.keys["rotate left"].down = false
      game.collides_down?.should be_false
      game.update(2.seconds)
      game.falling.pos.y.should eq(12.0)
      game.collides_down?.should be_true

      game.update(299.milliseconds)
      game.falling.same?(piece).should be_true
      game.update(1.millisecond)
      game.falling.same?(next_piece).should be_true
      game.field[6, 12].should eq(6u8)
    end
  end

  {false, true}.each do |blocked|
    it "continues the existing lock countdown after a #{blocked ? "blocked" : "successful"} grounded move" do
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 22.0]
        game.field[7, 22] = 1u8 if blocked
        piece = game.falling
        next_piece = game.upcoming.first
        game.update(250.milliseconds)

        game.keys["right"].down = true
        game.update(16.milliseconds)
        game.keys["right"].down = false
        game.falling.pos.x.should eq(blocked ? 5.0 : 6.0)
        game.update(33.milliseconds)
        game.falling.same?(piece).should be_true
        game.update(1.millisecond)
        game.falling.same?(next_piece).should be_true
      end
    end
  end

  it "continues the existing lock countdown after a rotation that stays grounded" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:T)
      game.falling.pos = PF2d::Vec[5.0, 10.0]
      game.field[6, 13] = 1u8
      piece = game.falling
      next_piece = game.upcoming.first
      game.update(250.milliseconds)

      game.keys["rotate left"].down = true
      game.update(16.milliseconds)
      game.keys["rotate left"].down = false
      game.collides_down?.should be_true
      game.update(33.milliseconds)
      game.falling.same?(piece).should be_true
      game.update(1.millisecond)
      game.falling.same?(next_piece).should be_true
      game.field[6, 12].should eq(6u8)
    end
  end

  {
    "left"  => {PF::Key::Code::A, PF::Key::Code::Left, -1},
    "right" => {PF::Key::Code::D, PF::Key::Code::Right, 1},
  }.each do |action, (letter, arrow, direction)|
    it "continues moving #{action} until both physical keys are released" do
      { {letter, arrow}, {arrow, letter} }.each do |(first, second)|
        with_falling_blocks do |game|
          game.falling = Shape.shape(:O)
          game.falling.pos = PF2d::Vec[5.0, 5.0]
          send_physical_key(game, first, true)
          game.update(0.seconds)
          game.falling.pos.x.should eq(5.0 + direction)

          send_physical_key(game, second, true)
          send_physical_key(game, first, false)
          game.update(200.milliseconds)
          game.falling.pos.x.should eq(5.0 + 2 * direction)

          send_physical_key(game, second, false)
          game.update(100.milliseconds)
          game.falling.pos.x.should eq(5.0 + 2 * direction)
        end
      end
    end

    it "preserves the #{action} repeat delay when a second physical key is pressed" do
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 5.0]
        send_physical_key(game, letter, true)
        game.update(150.milliseconds)
        game.falling.pos.x.should eq(5.0 + direction)

        send_physical_key(game, arrow, true)
        game.update(0.seconds)
        game.falling.pos.x.should eq(5.0 + direction)
        game.update(110.milliseconds)
        game.falling.pos.x.should eq(5.0 + 2 * direction)
      end
    end
  end

  it "continues soft dropping until both S and Down are released" do
    { {PF::Key::Code::S, PF::Key::Code::Down}, {PF::Key::Code::Down, PF::Key::Code::S} }.each do |(first, second)|
      with_falling_blocks do |game|
        game.falling = Shape.shape(:O)
        game.falling.pos = PF2d::Vec[5.0, 5.0]
        send_physical_key(game, first, true)
        game.update(100.milliseconds)

        send_physical_key(game, second, true)
        send_physical_key(game, first, false)
        previous_y = game.falling.pos.y
        game.update(100.milliseconds)
        (game.falling.pos.y - previous_y).should be > 1.0

        send_physical_key(game, second, false)
        previous_y = game.falling.pos.y
        game.update(100.milliseconds)
        (game.falling.pos.y - previous_y).should be_close(0.1, 1e-9)
      end
    end
  end

  it "combines W, Up and X into one clockwise action until all held aliases are released" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:T)
      game.falling.pos = PF2d::Vec[5.0, 5.0]
      expected = Shape.shape(:T)
      expected.rotate_right

      send_physical_key(game, PF::Key::Code::W, true)
      game.update(0.seconds)
      game.falling.data.should eq(expected.data)
      send_physical_key(game, PF::Key::Code::Up, true)
      game.update(0.seconds)
      game.falling.data.should eq(expected.data)
      send_physical_key(game, PF::Key::Code::W, false)
      game.update(0.seconds)
      game.falling.data.should eq(expected.data)

      send_physical_key(game, PF::Key::Code::Up, false)
      send_physical_key(game, PF::Key::Code::X, true)
      game.update(0.seconds)
      expected.rotate_right
      game.falling.data.should eq(expected.data)

      send_physical_key(game, PF::Key::Code::Z, true)
      game.update(0.seconds)
      expected.rotate_left
      game.falling.data.should eq(expected.data)
    end
  end

  it "uses the game's horizontal repeat timer instead of system key repeat events" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 5.0]
      send_physical_key(game, PF::Key::Code::D, true)
      game.update(150.milliseconds)
      game.falling.pos.x.should eq(6.0)

      send_physical_key(game, PF::Key::Code::D, true, repeated: true)
      game.update(0.seconds)
      game.falling.pos.x.should eq(6.0)
      game.update(110.milliseconds)
      game.falling.pos.x.should eq(7.0)
    end
  end

  it "hard drops once per physical Space press" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 5.0]
      next_piece = game.upcoming.first
      send_physical_key(game, PF::Key::Code::Space, true)
      game.update(0.seconds)
      game.falling.same?(next_piece).should be_true

      send_physical_key(game, PF::Key::Code::Space, true, repeated: true)
      game.update(0.seconds)
      game.falling.same?(next_piece).should be_true
      send_physical_key(game, PF::Key::Code::Space, false)
      send_physical_key(game, PF::Key::Code::Space, true)
      game.update(0.seconds)
      game.falling.same?(next_piece).should be_false
    end
  end

  it "resets once per physical Escape press" do
    with_falling_blocks do |game|
      game.field[1, 23] = 1u8
      next_piece = game.upcoming.first
      send_physical_key(game, PF::Key::Code::Escape, true)
      game.update(0.seconds)
      game.field[1, 23].should eq(0u8)
      game.falling.same?(next_piece).should be_true

      send_physical_key(game, PF::Key::Code::Escape, true, repeated: true)
      game.update(0.seconds)
      game.falling.same?(next_piece).should be_true
      send_physical_key(game, PF::Key::Code::Escape, false)
      send_physical_key(game, PF::Key::Code::Escape, true)
      game.update(0.seconds)
      game.falling.same?(next_piece).should be_false
    end
  end

  it "discards physical rotation aliases pressed during a line-clearing animation" do
    with_falling_blocks do |game|
      prepare_two_line_clear(game)
      hard_drop_piece(game)
      send_physical_key(game, PF::Key::Code::W, true)
      send_physical_key(game, PF::Key::Code::Up, true)
      game.update(100.milliseconds)
      send_physical_key(game, PF::Key::Code::W, false)
      game.update(200.milliseconds)
      game.update(0.seconds)
      game.falling.data.should eq(Shape.shape(:T).data)

      send_physical_key(game, PF::Key::Code::Up, false)
      send_physical_key(game, PF::Key::Code::X, true)
      game.update(0.seconds)
      expected = Shape.shape(:T)
      expected.rotate_right
      game.falling.data.should eq(expected.data)
    end
  end

  it "previews the exact hard-drop position for every shape and orientation" do
    Shape::SHAPES.each_key do |kind|
      4.times do |rotations|
        with_falling_blocks do |game|
          piece = Shape.shape(kind)
          rotations.times { piece.rotate_right }
          piece.pos = PF2d::Vec[5.0, 6.375]
          game.falling = piece
          occupied = piece.select { |(_, value)| value > 0 }
          bottom = occupied.max_of { |(point, _)| point.y }
          expected_position = PF2d::Vec[5, HEIGHT - 2 - bottom]
          expected_board = Board.new
          occupied.each { |(point, value)| expected_board[expected_position + point] = value }
          board = game.field.data.dup

          game.landing_position.should eq(expected_position)
          piece.pos.should eq(PF2d::Vec[5.0, 6.375])
          game.field.data.should eq(board)
          hard_drop_piece(game, 0.seconds)
          game.field.data.should eq(expected_board.data)
        end
      end
    end
  end

  it "previews the first supporting block without falling through a gap below it" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 5.2]
      game.field[6, 15] = 7u8

      game.landing_position.should eq(PF2d::Vec[5, 13])
      hard_drop_piece(game, 0.seconds)
      game.field[5, 13].should eq(4u8)
      game.field[6, 14].should eq(4u8)
      game.field[6, 15].should eq(7u8)
      game.field[6, 22].should eq(0u8)
    end
  end

  it "updates the landing preview after movement and rotation" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:T)
      game.falling.pos = PF2d::Vec[5.0, 5.0]
      game.field[6, 18] = 2u8
      game.landing_position.should eq(PF2d::Vec[5, 15])

      send_physical_key(game, PF::Key::Code::D, true)
      game.update(0.seconds)
      send_physical_key(game, PF::Key::Code::D, false)
      game.landing_position.should eq(PF2d::Vec[6, 16])

      send_physical_key(game, PF::Key::Code::Z, true)
      game.update(0.seconds)
      game.landing_position.should eq(PF2d::Vec[6, 21])
      game.falling.pos.should eq(PF2d::Vec[6.0, 5.0])
    end
  end

  it "renders the landing preview without changing the live piece or game state" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 5.2]
      game.field[6, 18] = 1u8
      board = game.field.data.dup
      cells = game.falling.data.dup
      queue = game.upcoming.dup

      2.times { game.frame(0.seconds) }

      game.falling.pos.should eq(PF2d::Vec[5.0, 5.2])
      game.falling.data.should eq(cells)
      game.field.data.should eq(board)
      game.upcoming.should eq(queue)
      game.state.should eq(GameState::Normal)
      game.cleared.should eq(0)
    end
  end

  it "keeps the landing position on the current row when the piece is already grounded" do
    with_falling_blocks do |game|
      game.falling = Shape.shape(:O)
      game.falling.pos = PF2d::Vec[5.0, 22.0]
      next_piece = game.upcoming.first

      game.landing_position.should eq(PF2d::Vec[5, 22])
      game.frame(0.seconds)
      hard_drop_piece(game, 0.seconds)
      game.falling.same?(next_piece).should be_true
      game.field[5, 22].should eq(4u8)
      game.field[6, 23].should eq(4u8)
    end
  end
end
