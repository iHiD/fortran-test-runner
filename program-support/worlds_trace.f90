! The procedures that bin/trace_lines.py puts in the traced copy of main.f90.
! worlds_trace.c keeps the state and sends the events.
!
! worlds_set takes a value of any type and rank, so the rewriter only needs a variable's name.
! That needs Fortran 2018, so this module is compiled with -std=f2018, and the student's code keeps its own options.
module worlds_trace
  use, intrinsic :: iso_c_binding, only: c_char, c_int, c_null_char
  use, intrinsic :: iso_fortran_env, only: int8, int16, int64, real32, real64
  implicit none
  private

  public :: worlds_line, worlds_begin, worlds_at, worlds_set

  ! The tracer clears it once the program has run as many lines as it reports.
  integer(c_int), bind(c, name="worlds_tracing") :: tracing = 1

  ! An array shows this many items at most, and a value this many characters.
  integer, parameter :: item_limit = 20, text_limit = 100

  interface
    ! Sends @line_started for the line, after the changes that the frame's last line made.
    subroutine worlds_line(line) bind(c, name="worlds_line")
      import :: c_int
      integer(c_int), value :: line
    end subroutine

    ! Sets the frame's line without sending it, so a procedure's arguments are sent on the line that names it.
    subroutine worlds_begin(line) bind(c, name="worlds_begin")
      import :: c_int
      integer(c_int), value :: line
    end subroutine

    subroutine worlds_value(name, text) bind(c, name="worlds_value")
      import :: c_char
      character(kind=c_char), intent(in) :: name(*), text(*)
    end subroutine
  end interface

contains

  ! Sends the line from inside a condition, such as that of `else if`, where no statement can go.
  logical function worlds_at(line)
    integer(c_int), intent(in) :: line

    call worlds_line(line)
    worlds_at = .true.
  end function

  ! Sends the variable's value if it changed, or if this frame hasn't sent it yet.
  subroutine worlds_set(name, v)
    character(len=*), intent(in) :: name
    class(*), intent(in) :: v(..)
    character(len=:), allocatable :: text
    integer :: i

    if (tracing == 0) return
    select rank (v)
    rank (0)
      text = scalar_text(v)
    rank (1)
      text = "["
      do i = 1, min(size(v), item_limit)
        if (i > 1) text = text // ", "
        text = text // scalar_text(v(i))
      end do
      if (size(v) > item_limit) text = text // ", ..."
      text = text // "]"
    rank default
      text = "<array>"
    end select
    call worlds_value(name // c_null_char, text // c_null_char)
  end subroutine

  function scalar_text(v) result(text)
    class(*), intent(in) :: v
    character(len=:), allocatable :: text
    character(len=64) :: buffer

    select type (v)
    type is (integer)
      write (buffer, '(I0)') v
    type is (integer(int8))
      write (buffer, '(I0)') v
    type is (integer(int16))
      write (buffer, '(I0)') v
    type is (integer(int64))
      write (buffer, '(I0)') v
    type is (real(real32))
      write (buffer, '(G0)') v
    type is (real(real64))
      write (buffer, '(G0)') v
    type is (logical)
      if (v) then
        buffer = ".true."
      else
        buffer = ".false."
      end if
    type is (character(len=*))
      if (len_trim(v) > text_limit) then
        text = '"' // v(1:text_limit) // '..."'
      else
        text = '"' // trim(v) // '"'
      end if
      return
    class default
      buffer = "<value>"
    end select
    text = trim(adjustl(buffer))
  end function
end module
