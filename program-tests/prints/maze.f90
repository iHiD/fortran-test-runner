module maze
  use interop, only: exec_interop
  implicit none
  private

  public :: move
  public :: turn_left
  public :: can_move

contains

  subroutine move()
    character(len=:), allocatable :: reply

    reply = exec_interop("move")
  end subroutine

  subroutine turn_left()
    character(len=:), allocatable :: reply

    reply = exec_interop("turn_left")
  end subroutine

  function can_move() result(answer)
    logical :: answer
    character(len=:), allocatable :: reply

    reply = exec_interop("can_move")
    answer = reply == "true"
  end function

end module
