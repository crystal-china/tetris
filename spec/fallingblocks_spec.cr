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
end
