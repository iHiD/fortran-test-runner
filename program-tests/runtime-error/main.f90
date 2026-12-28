module walls
  implicit none
contains
  subroutine build(count)
    integer, intent(in) :: count
    integer, allocatable :: bricks(:)

    allocate(bricks(count))
    allocate(bricks(count))
  end subroutine
end module

program main
  use maze
  use walls
  implicit none

  call move()
  call build(3)
end program
