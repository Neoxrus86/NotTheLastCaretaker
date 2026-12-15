namespace NotTheLastCaretaker
{
    // the window, dark and amber like the website
    static class Ui
    {
        public const string Xaml = @"
<Window xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation'
        xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'
        Title='Not the Last Caretaker' Width='1060' Height='780' MinWidth='900' MinHeight='640'
        WindowStartupLocation='CenterScreen' Background='#0B0C0E' FontFamily='Segoe UI' FontSize='15' Foreground='#F4F1EA'
        UseLayoutRounding='True' TextOptions.TextFormattingMode='Display'>
  <Window.Resources>
    <SolidColorBrush x:Key='Ink' Color='#F4F1EA'/>
    <SolidColorBrush x:Key='Muted' Color='#A9ADB3'/>
    <SolidColorBrush x:Key='Warn' Color='#FF8A6B'/>
    <SolidColorBrush x:Key='Amber' Color='#FF9D1E'/>
    <SolidColorBrush x:Key='Panel' Color='#14161A'/>
    <Style x:Key='Head' TargetType='TextBlock'>
      <Setter Property='FontFamily' Value='Bahnschrift SemiBold, Segoe UI Semibold'/>
      <Setter Property='FontSize' Value='13'/>
      <Setter Property='Foreground' Value='#A9ADB3'/>
      <Setter Property='Margin' Value='0,0,0,8'/>
    </Style>
    <Style x:Key='Card' TargetType='Border'>
      <Setter Property='Background' Value='#14161A'/>
      <Setter Property='BorderBrush' Value='#262A30'/>
      <Setter Property='BorderThickness' Value='1'/>
      <Setter Property='CornerRadius' Value='6'/>
      <Setter Property='Padding' Value='18'/>
      <Setter Property='Margin' Value='0,0,0,14'/>
    </Style>
    <Style x:Key='Row' TargetType='Border'>
      <Setter Property='Background' Value='#0F1114'/>
      <Setter Property='BorderBrush' Value='#262A30'/>
      <Setter Property='BorderThickness' Value='1'/>
      <Setter Property='CornerRadius' Value='4'/>
      <Setter Property='Padding' Value='12,10'/>
      <Setter Property='Margin' Value='0,0,0,8'/>
    </Style>
    <Style TargetType='TextBox'>
      <Setter Property='Background' Value='#0B0C0E'/>
      <Setter Property='Foreground' Value='#F4F1EA'/>
      <Setter Property='BorderBrush' Value='#30343B'/>
      <Setter Property='CaretBrush' Value='#FF9D1E'/>
      <Setter Property='BorderThickness' Value='1'/>
      <Setter Property='SelectionBrush' Value='#FF9D1E'/>
      <Setter Property='Padding' Value='8,0'/>
      <Setter Property='MinHeight' Value='40'/>
      <Setter Property='VerticalContentAlignment' Value='Center'/>
      <Setter Property='Template'>
        <Setter.Value>
          <ControlTemplate TargetType='TextBox'>
            <Border x:Name='b' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}' BorderThickness='{TemplateBinding BorderThickness}' CornerRadius='4'>
              <ScrollViewer x:Name='PART_ContentHost' Margin='{TemplateBinding Padding}' VerticalAlignment='{TemplateBinding VerticalContentAlignment}'/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='b' Property='BorderBrush' Value='#FF9D1E'/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType='Button'>
      <Setter Property='Background' Value='#FF9D1E'/>
      <Setter Property='Foreground' Value='#140B00'/>
      <Setter Property='FontWeight' Value='SemiBold'/>
      <Setter Property='FontSize' Value='16'/>
      <Setter Property='MinHeight' Value='46'/>
      <Setter Property='Padding' Value='22,0'/>
      <Setter Property='Cursor' Value='Hand'/>
      <Setter Property='Template'>
        <Setter.Value>
          <ControlTemplate TargetType='Button'>
            <Border x:Name='b' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}' BorderThickness='{TemplateBinding BorderThickness}' CornerRadius='4' Padding='{TemplateBinding Padding}'>
              <ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property='IsMouseOver' Value='True'><Setter TargetName='b' Property='Opacity' Value='0.86'/></Trigger>
              <Trigger Property='IsPressed' Value='True'><Setter TargetName='b' Property='Opacity' Value='0.72'/></Trigger>
              <Trigger Property='IsEnabled' Value='False'><Setter TargetName='b' Property='Opacity' Value='0.35'/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key='Line' TargetType='Button' BasedOn='{StaticResource {x:Type Button}}'>
      <Setter Property='Background' Value='Transparent'/>
      <Setter Property='Foreground' Value='#F4F1EA'/>
      <Setter Property='BorderBrush' Value='#4A4F57'/>
      <Setter Property='BorderThickness' Value='1'/>
    </Style>
    <Style x:Key='Small' TargetType='Button' BasedOn='{StaticResource {x:Type Button}}'>
      <Setter Property='MinHeight' Value='38'/>
      <Setter Property='FontSize' Value='14'/>
      <Setter Property='Padding' Value='16,0'/>
      <Setter Property='Margin' Value='12,0,0,0'/>
      <Setter Property='VerticalAlignment' Value='Center'/>
    </Style>
    <Style TargetType='CheckBox'>
      <Setter Property='Foreground' Value='#D9D7D1'/>
      <Setter Property='Cursor' Value='Hand'/>
    </Style>
    <Style TargetType='Hyperlink'>
      <Setter Property='Foreground' Value='#D9D7D1'/>
      <Setter Property='TextDecorations' Value='None'/>
    </Style>
    <Style TargetType='ScrollBar'>
      <Setter Property='Width' Value='8'/>
      <Setter Property='MinWidth' Value='8'/>
      <Setter Property='Template'>
        <Setter.Value>
          <ControlTemplate TargetType='ScrollBar'>
            <Track x:Name='PART_Track' IsDirectionReversed='True'>
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType='Thumb'><Border Background='#3A3F47' CornerRadius='4' Margin='1,0'/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType='ComboBoxItem'>
      <Setter Property='Foreground' Value='#F4F1EA'/>
      <Setter Property='Padding' Value='10,8'/>
      <Setter Property='Template'>
        <Setter.Value>
          <ControlTemplate TargetType='ComboBoxItem'>
            <Border x:Name='b' Background='Transparent' Padding='{TemplateBinding Padding}'><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property='IsHighlighted' Value='True'><Setter TargetName='b' Property='Background' Value='#2A2E35'/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType='ComboBox'>
      <Setter Property='Foreground' Value='#F4F1EA'/>
      <Setter Property='Cursor' Value='Hand'/>
      <Setter Property='Template'>
        <Setter.Value>
          <ControlTemplate TargetType='ComboBox'>
            <Grid>
              <ToggleButton x:Name='t' Focusable='False' ClickMode='Press' IsChecked='{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}'>
                <ToggleButton.Template>
                  <ControlTemplate TargetType='ToggleButton'>
                    <Border x:Name='b' Background='#0B0C0E' BorderBrush='#30343B' BorderThickness='1' CornerRadius='4'>
                      <Path HorizontalAlignment='Right' VerticalAlignment='Center' Margin='0,0,14,0' Data='M0,0 L5,5 L10,0' Stroke='#FF9D1E' StrokeThickness='2'/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property='IsMouseOver' Value='True'><Setter TargetName='b' Property='BorderBrush' Value='#FF9D1E'/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter IsHitTestVisible='False' Margin='10,0,34,0' VerticalAlignment='Center'
                                Content='{TemplateBinding SelectionBoxItem}' ContentTemplate='{TemplateBinding SelectionBoxItemTemplate}'/>
              <Popup IsOpen='{TemplateBinding IsDropDownOpen}' Placement='Bottom' AllowsTransparency='True' Focusable='False' PopupAnimation='Fade'>
                <Border Background='#1A1D22' BorderBrush='#30343B' BorderThickness='1' CornerRadius='4' Margin='0,4,0,0'
                        MinWidth='{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}' MaxHeight='300'>
                  <ScrollViewer><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Margin='28,22,28,18'>
    <Grid.RowDefinitions>
      <RowDefinition Height='Auto'/>
      <RowDefinition Height='Auto'/>
      <RowDefinition Height='*'/>
      <RowDefinition Height='Auto'/>
    </Grid.RowDefinitions>

    <DockPanel Margin='0,0,0,18'>
      <StackPanel Orientation='Horizontal' DockPanel.Dock='Left' VerticalAlignment='Center'>
        <Canvas Width='34' Height='20' Margin='0,0,12,0'>
          <Ellipse Width='20' Height='20' Fill='#FF9D1E'/>
          <Ellipse Canvas.Left='13' Width='20' Height='20' Stroke='#FF9D1E' StrokeThickness='3'/>
        </Canvas>
        <TextBlock Text='Not the Last Caretaker' FontFamily='Bahnschrift SemiBold, Segoe UI Semibold' FontSize='24'/>
      </StackPanel>
      <TextBlock x:Name='Versions' DockPanel.Dock='Right' HorizontalAlignment='Right' VerticalAlignment='Center' Foreground='#A9ADB3' FontSize='13'/>
    </DockPanel>

    <Border x:Name='BannerBox' Grid.Row='1' Visibility='Collapsed' Background='#2A1C08' BorderBrush='#FF9D1E' BorderThickness='1' CornerRadius='6' Padding='16,10' Margin='0,0,0,14'>
      <DockPanel>
        <Button x:Name='BannerBtn' DockPanel.Dock='Right' Style='{StaticResource Small}' Content='Releases'/>
        <TextBlock x:Name='BannerText' TextWrapping='Wrap' VerticalAlignment='Center'/>
      </DockPanel>
    </Border>

    <Grid Grid.Row='2'>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width='5*'/>
        <ColumnDefinition Width='24'/>
        <ColumnDefinition Width='7*'/>
      </Grid.ColumnDefinitions>

      <ScrollViewer VerticalScrollBarVisibility='Auto'>
        <StackPanel>
          <Border Style='{StaticResource Card}'>
            <StackPanel>
              <TextBlock Style='{StaticResource Head}' Text='YOUR NAME IN GAME'/>
              <TextBox x:Name='Name' MaxLength='20'/>
              <TextBlock Style='{StaticResource Head}' Text='PASSWORD, THE SAME FOR BOTH' Margin='0,16,0,8'/>
              <TextBox x:Name='Password' MaxLength='40'/>
            </StackPanel>
          </Border>
          <Border Style='{StaticResource Card}'>
            <StackPanel>
              <DockPanel Margin='0,0,0,8'>
                <Button x:Name='RefreshSaves' DockPanel.Dock='Right' Style='{StaticResource Line}' MinHeight='28' FontSize='12' Padding='10,0' Content='Refresh'/>
                <TextBlock Style='{StaticResource Head}' Text='HOST A GAME' Margin='0' VerticalAlignment='Center'/>
              </DockPanel>
              <TextBlock Foreground='#A9ADB3' FontSize='13' TextWrapping='Wrap' Margin='0,0,0,10' Text='Pick the save to play together. Your friend gets a copy in a slot of their own.'/>
              <ComboBox x:Name='Saves' MinHeight='40' FontSize='14' VerticalContentAlignment='Center'/>
              <Button x:Name='HostBtn' Content='Host' Margin='0,14,0,0'/>
            </StackPanel>
          </Border>
          <Border Style='{StaticResource Card}'>
            <StackPanel>
              <TextBlock Style='{StaticResource Head}' Text='YOUR INVITE CODE'/>
              <DockPanel>
                <Button x:Name='CopyCode' DockPanel.Dock='Right' Style='{StaticResource Small}' Content='Copy'/>
                <TextBlock x:Name='InviteCode' FontFamily='Consolas' FontSize='20' VerticalAlignment='Center' Foreground='#FF9D1E'/>
              </DockPanel>
              <TextBlock Foreground='#A9ADB3' FontSize='13' TextWrapping='Wrap' Margin='0,10,0,0' Text='For a friend who does not see you in the list, for example on Tailscale. Your addresses:'/>
              <TextBlock x:Name='Addresses' Foreground='#A9ADB3' FontSize='13' TextWrapping='Wrap' Margin='0,2,0,0' FontFamily='Consolas'/>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>

      <Grid Grid.Column='2'>
        <Grid.RowDefinitions>
          <RowDefinition Height='Auto'/>
          <RowDefinition Height='Auto'/>
          <RowDefinition Height='*'/>
        </Grid.RowDefinitions>
        <Border Style='{StaticResource Card}'>
          <StackPanel>
            <TextBlock Style='{StaticResource Head}' Text='FRIENDS ON YOUR NETWORK'/>
            <TextBlock x:Name='NoPeers' Foreground='#A9ADB3' FontSize='13' TextWrapping='Wrap' Text='Nobody yet. Friends appear here when they open the launcher on the same Wi-Fi, Hamachi or Radmin network.'/>
            <StackPanel x:Name='PeerList'/>
            <TextBlock Style='{StaticResource Head}' Text='OR JOIN BY ADDRESS OR CODE' Margin='0,14,0,8'/>
            <DockPanel>
              <Button x:Name='JoinBtn' DockPanel.Dock='Right' Content='Join' Margin='12,0,0,0'/>
              <TextBox x:Name='JoinAddress'/>
            </DockPanel>
          </StackPanel>
        </Border>
        <Border Grid.Row='1' Style='{StaticResource Card}'>
          <StackPanel>
            <DockPanel>
              <Ellipse x:Name='StateDot' Width='12' Height='12' Margin='0,0,12,0' VerticalAlignment='Center' Fill='#6B6F76'/>
              <TextBlock x:Name='StateText' FontFamily='Bahnschrift SemiBold, Segoe UI Semibold' FontSize='19' TextWrapping='Wrap' VerticalAlignment='Center'/>
            </DockPanel>
            <DockPanel Margin='0,14,0,0'>
              <Button x:Name='StopBtn' DockPanel.Dock='Right' Style='{StaticResource Line}' Content='Stop' Margin='12,0,0,0' Visibility='Collapsed'/>
              <Button x:Name='PlayBtn' Content='Start the game'/>
            </DockPanel>
            <CheckBox x:Name='AutoStart' Margin='0,12,0,0' Content='Start the game and load the save by itself when we are connected'/>
          </StackPanel>
        </Border>
        <Border Grid.Row='2' Style='{StaticResource Card}' Margin='0'>
          <TextBox x:Name='LogBox' IsReadOnly='True' TextWrapping='Wrap' VerticalScrollBarVisibility='Auto' VerticalContentAlignment='Top'
                   FontFamily='Consolas' FontSize='12' Foreground='#A9ADB3' BorderThickness='0' Background='Transparent' Padding='0'/>
        </Border>
      </Grid>
    </Grid>

    <TextBlock Grid.Row='3' Margin='0,14,0,0' FontSize='13' Foreground='#A9ADB3'>
      <Hyperlink x:Name='LogsLink'>Save local logs</Hyperlink><Run Text='     '/>
      <Hyperlink x:Name='DiagLink' ToolTip='Save local co-op diagnostics and show recent copies'>Diagnostics</Hyperlink><Run Text='     '/>
      <Hyperlink x:Name='BugLink'>Troubleshooting</Hyperlink><Run Text='     '/>
      <Hyperlink x:Name='SiteLink'>GitHub</Hyperlink><Run Text='     '/>
      <Hyperlink x:Name='FolderLink'>Game folder</Hyperlink><Run Text='     Fan-made, not affiliated with the developers.'/>
    </TextBlock>
  </Grid>
</Window>";
    }
}
