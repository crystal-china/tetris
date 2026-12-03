require "spec"
require "../src/board"

private def fill_row(board, y, value = 1u8)
  (1...board.width - 1).each { |x| board[x, y] = value }
end

describe Board do
  it "keeps a ten-column, twenty-row playfield with a hidden spawn area" do
    board = Board.new
    (board.width - 2).should eq(10)
    (board.height - Board::HIDDEN_ROWS - 1).should eq(20)
    board.full_lines.should be_empty
    board.clear_lines.should eq(0)
  end

  it "moves whole rows down without changing columns or walls" do
    board = Board.new
    board[1, 0] = 2u8
    board[9, 22] = 3u8
    fill_row(board, 23)

    board.clear_lines.should eq(1)

    board[1, 1].should eq(2u8)
    board[9, 23].should eq(3u8)
    (1...board.width - 1).each { |x| board[x, 0].should eq(0u8) }
    (0...board.height).each do |y|
      board[0, y].should eq(Board::WALL)
      board[board.width - 1, y].should eq(Board::WALL)
    end
    board.row(board.height - 1).all? { |cell| cell == Board::WALL }.should be_true
  end

  it "clears separated rows while preserving the order of surviving rows" do
    board = Board.new
    board[2, 20] = 2u8
    board[3, 22] = 3u8
    fill_row(board, 21)
    fill_row(board, 23)

    board.full_lines.should eq([21, 23])
    board.clear_lines.should eq(2)
    board[2, 22].should eq(2u8)
    board[3, 23].should eq(3u8)
    board.full_lines.should be_empty
  end

  it "clears four adjacent rows and empties the newly exposed rows" do
    board = Board.new
    board[4, 19] = 7u8
    20.upto(23) { |y| fill_row(board, y) }

    board.clear_lines.should eq(4)
    board[4, 23].should eq(7u8)
    0.upto(3) do |y|
      (1...board.width - 1).each { |x| board[x, y].should eq(0u8) }
    end
    board.clear_lines.should eq(0)
  end
end
