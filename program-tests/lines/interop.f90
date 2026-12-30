module interop
  use, intrinsic :: iso_c_binding, only: c_char, c_int, c_null_char
  implicit none
  private

  public :: exec_interop, interop_text

  ! One argument of a call, as the text that goes down the pipe, with a tab in front.
  interface interop_text
    module procedure text_of_integer, text_of_logical, text_of_string
  end interface

  interface
    function interop_send(name, arguments, reply, reply_size) bind(c, name="interop_send")
      import :: c_char, c_int
      character(kind=c_char), intent(in) :: name(*)
      character(kind=c_char), intent(in) :: arguments(*)
      character(kind=c_char), intent(inout) :: reply(*)
      integer(c_int), value :: reply_size
      integer(c_int) :: interop_send
    end function
  end interface

contains

  ! Sends a call and returns the reply's value.
  ! interop.c finds the line of the student's code that made the call.
  function exec_interop(name, arguments) result(reply)
    character(len=*), intent(in) :: name
    character(len=*), intent(in), optional :: arguments
    character(len=:), allocatable :: reply
    character(kind=c_char, len=4096) :: buffer
    integer(c_int) :: length

    if (present(arguments)) then
      length = interop_send(name // c_null_char, arguments // c_null_char, buffer, len(buffer))
    else
      length = interop_send(name // c_null_char, c_null_char, buffer, len(buffer))
    end if
    reply = buffer(1:length)
  end function

  function text_of_integer(value) result(text)
    integer, intent(in) :: value
    character(len=:), allocatable :: text
    character(len=32) :: digits

    write (digits, '(I0)') value
    text = achar(9) // trim(digits)
  end function

  function text_of_logical(value) result(text)
    logical, intent(in) :: value
    character(len=:), allocatable :: text

    if (value) then
      text = achar(9) // "true"
    else
      text = achar(9) // "false"
    end if
  end function

  function text_of_string(value) result(text)
    character(len=*), intent(in) :: value
    character(len=:), allocatable :: text

    text = achar(9) // value
  end function

end module
