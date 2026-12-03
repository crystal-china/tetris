require "pf2d"

class Board < PF2d::Grid(UInt8)
  WIDTH       =  12
  HEIGHT      =  25
  HIDDEN_ROWS =   4
  WALL        = 8u8

  def initialize(width = WIDTH, height = HEIGHT)
    super(width, height) do |p, size|
      p.x == 0 || p.x == size.x - 1 || p.y == size.y - 1 ? WALL : 0u8
    end
  end

  def full_lines : Array(Int32)
    (HIDDEN_ROWS...height - 1).select do |y|
      (1...width - 1).all? { |x| self[x, y] > 0 }
    end
  end

  def clear_lines : Int32
    rows = full_lines
    return 0 if rows.empty?

    destination = height - 2
    (height - 2).downto(0) do |source|
      next if rows.includes?(source)

      (1...width - 1).each do |x|
        self[x, destination] = self[x, source]
      end
      destination -= 1
    end
    0.upto(destination) do |y|
      (1...width - 1).each { |x| self[x, y] = 0u8 }
    end
    rows.size
  end
end
