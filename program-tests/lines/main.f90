module steps
  implicit none
contains
  function walk(count) result(done)
    integer, intent(in) :: count
    integer :: done
    integer :: i

    done = 0
    do i = 1, count
      call move()
      done = done + 1
    end do
  end function

  subroutine bump(value)
    integer, intent(inout) :: value

    value = value + 1
  end subroutine

  subroutine move()
    use maze, only: maze_move => move
    call maze_move()
  end subroutine
end module

program main
  use maze, only: turn_left, can_move
  use steps
  implicit none

  integer :: x
  real :: half
  character(len=10) :: name
  logical :: ok
  integer :: numbers(3)

  x = walk(2)
  half = x / 4.0
  call turn_left(); call turn_left()
  if (x > 5) then
    x = 0
  else if (x > 1) then
    x = 7
  end if
  call bump(x)
  name = "bob"
  ok = .true.
  numbers = [1, 2, 3]
  numbers(2) = 20
  do while (x < 9)
    x = x + 1
  end do
  if (can_move()) ok = .false.
  print '(A)', trim(name)
end program
